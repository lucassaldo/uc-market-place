#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../../.." && pwd)"
LOCAL_PROJECT="$SCRIPT_DIR/local-supabase"
DATABASE_URL="host=127.0.0.1 hostaddr=127.0.0.1 port=55322 dbname=postgres user=postgres sslmode=disable"
PGPASSWORD="uc-market-test-only-password"
DB_CONTAINER="supabase_db_uc-market-pg-tests"
unset PGOPTIONS PGSERVICE PGSERVICEFILE
export PGPASSWORD

DUMP_FILE="$SCRIPT_DIR/fixtures/uc-market-public-schema.sql"
TRANSITION_MIGRATION="$REPO_ROOT/app/supabase/migrations/20261014190000_allow_authorized_cash_purchase_transition.sql"
LISTING_STATUS_MIGRATION="$REPO_ROOT/app/supabase/migrations/20261101190000_prevent_manual_listing_sales.sql"
TEST_FILE="$SCRIPT_DIR/purchase_transition_security.test.sql"

MODE="${1:---prepare-and-test}"
if [[ $# -gt 1 || ( "$MODE" != "--prepare-and-test" && "$MODE" != "--test-only" ) ]]; then
  printf 'Usage: %s [--prepare-and-test|--test-only]\n' "$0" >&2
  exit 2
fi

for command_name in docker psql supabase; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    printf 'Required command not found: %s\n' "$command_name" >&2
    exit 1
  fi
done

if [[ ! -s "$DUMP_FILE" || ! -s "$TRANSITION_MIGRATION" || ! -s "$LISTING_STATUS_MIGRATION" || ! -s "$TEST_FILE" ]]; then
  printf 'A schema fixture, migration, or pgTAP test file is missing.\n' >&2
  exit 1
fi

DOCKER_CONTEXT="$(docker context show)"
DOCKER_ENDPOINT="$(docker context inspect "$DOCKER_CONTEXT" --format '{{.Endpoints.docker.Host}}')"
if [[ -n "${DOCKER_HOST:-}" || "$DOCKER_ENDPOINT" != unix://* ]]; then
  printf 'Refusing non-local Docker engine; the dedicated test stack must use a local Unix-socket Docker context.\n' >&2
  exit 1
fi

supabase --workdir "$LOCAL_PROJECT" start --exclude realtime

DB_CONTAINER_RUNNING="$(docker inspect -f '{{.State.Running}}' "$DB_CONTAINER" 2>/dev/null || true)"
DB_CONTAINER_PORT="$(docker port "$DB_CONTAINER" 5432/tcp 2>/dev/null || true)"
if [[ "$DB_CONTAINER_RUNNING" != true || "$DB_CONTAINER_PORT" != "127.0.0.1:55322" ]]; then
  printf 'Refusing database target: expected the dedicated Supabase PG container bound only to 127.0.0.1:55322.\n' >&2
  exit 1
fi
for service in auth storage; do
  SERVICE_CONTAINER_RUNNING="$(
    docker inspect -f '{{.State.Running}}' "supabase_${service}_uc-market-pg-tests" 2>/dev/null || true
  )"
  if [[ "$SERVICE_CONTAINER_RUNNING" != true ]]; then
    printf 'Required official Supabase %s service is not running in the isolated project.\n' "$service" >&2
    exit 1
  fi
done

psql_local() {
  psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 "$@"
}

CONTAINER_SYSTEM_ID="$(docker exec "$DB_CONTAINER" psql -U postgres -d postgres -XqAt -v ON_ERROR_STOP=1 -c 'SELECT system_identifier FROM pg_control_system()')"
if [[ -z "$CONTAINER_SYSTEM_ID" ]]; then
  printf 'Could not identify the dedicated local PostgreSQL cluster.\n' >&2
  exit 1
fi
PREFLIGHT="$(psql_local -qAt -F '|' -c "
  SELECT current_database(),
         current_user,
         session_user,
         current_setting('server_version_num'),
         (SELECT system_identifier::text FROM pg_control_system()),
         to_regclass('auth.users') IS NOT NULL,
         to_regprocedure('auth.uid()') IS NOT NULL,
         to_regprocedure('auth.role()') IS NOT NULL,
         to_regclass('storage.objects') IS NOT NULL,
         to_regprocedure('storage.foldername(text)') IS NOT NULL,
         to_regnamespace('extensions') IS NOT NULL,
         (SELECT count(*) = 5
            FROM information_schema.columns
           WHERE table_schema = 'auth'
             AND table_name = 'users'
             AND column_name IN ('id', 'aud', 'role', 'email', 'raw_user_meta_data')),
         (SELECT count(*) = 3
            FROM pg_roles
           WHERE rolname IN ('anon', 'authenticated', 'service_role')),
         (SELECT default_version = '1.3.5'
            FROM pg_available_extensions
           WHERE name = 'pgtap'),
         NOT EXISTS (
           SELECT 1
             FROM pg_extension e
             JOIN pg_namespace n ON n.oid = e.extnamespace
            WHERE e.extname = 'pgtap'
              AND (e.extversion <> '1.3.5' OR n.nspname <> 'extensions')
         ),
         (SELECT count(*) = 0
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public'
             AND c.relkind IN ('r', 'p', 'v', 'm', 'S', 'f')),
         (SELECT count(*) = 0
            FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace
           WHERE n.nspname = 'public'),
         (SELECT count(*) = 0 FROM auth.users)
")"

IFS='|' read -r DB_NAME DB_USER SESSION_USER PG_VERSION HOST_SYSTEM_ID \
  HAS_AUTH_USERS HAS_AUTH_UID HAS_AUTH_ROLE HAS_STORAGE_OBJECTS HAS_STORAGE_FOLDERNAME \
  HAS_EXTENSIONS_SCHEMA HAS_AUTH_USER_COLUMNS HAS_SUPABASE_ROLES HAS_PGTAP_PACKAGE \
  HAS_PGTAP_COMPATIBLE PUBLIC_RELATION_COUNT PUBLIC_FUNCTION_COUNT AUTH_USER_COUNT \
  <<< "$PREFLIGHT"

if [[ "$DB_NAME" != "postgres" || "$DB_USER" != "postgres" || "$SESSION_USER" != "postgres" \
   || "$PG_VERSION" -lt 170000 || "$PG_VERSION" -ge 180000 \
   || "$HOST_SYSTEM_ID" != "$CONTAINER_SYSTEM_ID" ]]; then
  printf 'Refusing non-test database target: host connection does not match the dedicated local PG17 container.\n' >&2
  exit 1
fi

if [[ "$HAS_AUTH_USERS" != t || "$HAS_AUTH_UID" != t || "$HAS_AUTH_ROLE" != t \
   || "$HAS_STORAGE_OBJECTS" != t || "$HAS_STORAGE_FOLDERNAME" != t \
   || "$HAS_EXTENSIONS_SCHEMA" != t || "$HAS_AUTH_USER_COLUMNS" != t \
   || "$HAS_SUPABASE_ROLES" != t \
   || "$HAS_PGTAP_PACKAGE" != t || "$HAS_PGTAP_COMPATIBLE" != t ]]; then
  printf 'Required official Supabase Auth/Storage/roles or compatible pgTAP 1.3.5 dependency is missing; stopping without applying SQL.\n' >&2
  exit 1
fi

if [[ "$MODE" == "--prepare-and-test" ]]; then
  if [[ "$PUBLIC_RELATION_COUNT" != 0 \
     || "$PUBLIC_FUNCTION_COUNT" != 0 \
     || "$AUTH_USER_COUNT" != 0 ]]; then
    printf 'Refusing preparation: public schema is not pristine or auth.users contains rows.\n' >&2
    exit 1
  fi

  SOURCE_URL="${UC_MARKET_SOURCE_READONLY_URL:-}"
  if [[ -z "$SOURCE_URL" ]]; then
    if [[ ! -t 0 ]]; then
      printf 'Set UC_MARKET_SOURCE_READONLY_URL to a read-only source connection before preparation.\n' >&2
      exit 1
    fi
    read -r -s -p 'Read-only source PostgreSQL URL for the Auth profile trigger: ' SOURCE_URL
    printf '\n'
  fi

  AUTH_TRIGGER_INFO="$(
    psql "$SOURCE_URL" -XqAt -v ON_ERROR_STOP=1 -F $'\t' -c "
      BEGIN READ ONLY;
      SELECT t.tgname, pg_get_triggerdef(t.oid)
        FROM pg_trigger t
        JOIN pg_proc p ON p.oid = t.tgfoid
       WHERE t.tgrelid = 'auth.users'::regclass
         AND p.oid = 'public.handle_new_user()'::regprocedure
         AND t.tgtype = 5
         AND t.tgenabled <> 'D';
      COMMIT;
    "
  )"

  if [[ -z "$AUTH_TRIGGER_INFO" || "$AUTH_TRIGGER_INFO" == *$'\n'* ]]; then
    printf 'Could not confirm exactly one enabled AFTER INSERT trigger using public.handle_new_user() on auth.users. No schema was applied.\n' >&2
    exit 1
  fi
  IFS=$'\t' read -r AUTH_TRIGGER_NAME AUTH_TRIGGER_DDL <<< "$AUTH_TRIGGER_INFO"
  if [[ ! "$AUTH_TRIGGER_NAME" =~ ^[a-zA-Z_][a-zA-Z0-9_$]*$ \
     || "$AUTH_TRIGGER_DDL" != CREATE* \
     || "$AUTH_TRIGGER_DDL" != *" ON auth.users "* \
     || "$AUTH_TRIGGER_DDL" != *"EXECUTE FUNCTION public.handle_new_user()"* ]]; then
    printf 'The source trigger definition is not the expected plain Auth profile trigger; no schema was applied.\n' >&2
    exit 1
  fi

  LOCAL_TRIGGER_NAME_EXISTS="$(psql_local -qAt -v trigger_name="$AUTH_TRIGGER_NAME" -c "
    SELECT EXISTS (
      SELECT 1
        FROM pg_trigger
       WHERE tgrelid = 'auth.users'::regclass
         AND tgname = :'trigger_name'
         AND NOT tgisinternal
    )
  ")"
  if [[ "$LOCAL_TRIGGER_NAME_EXISTS" != f ]]; then
    printf 'Refusing to replace an existing auth.users trigger named %s.\n' "$AUTH_TRIGGER_NAME" >&2
    exit 1
  fi

  {
    printf '%s\n' 'CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;'
    cat -- "$DUMP_FILE"
    printf '\n%s;\n' "$AUTH_TRIGGER_DDL"
    cat -- "$TRANSITION_MIGRATION"
    cat -- "$LISTING_STATUS_MIGRATION"
  } | psql "$DATABASE_URL" -X -1 -v ON_ERROR_STOP=1 -q

  printf 'Restored public schema, original Auth profile trigger, and authorized purchase-transition migration.\n'
fi

READY="$(psql_local -qAt -F '|' -c "
  SELECT to_regclass('public.listings') IS NOT NULL
     AND to_regclass('public.profiles') IS NOT NULL
     AND to_regclass('public.purchases') IS NOT NULL
     AND to_regprocedure('public.respond_to_purchase_request(uuid,text)') IS NOT NULL
     AND to_regprocedure('public.begin_cash_purchase(uuid)') IS NOT NULL
     AND to_regprocedure('public.confirm_cash_purchase(uuid)') IS NOT NULL
     AND to_regprocedure('public.complete_online_purchase(uuid,bigint,text,text)') IS NOT NULL
     AND to_regprocedure('public.enforce_purchase_status_update()') IS NOT NULL
     AND to_regprocedure('public.guard_purchase_state_changes()') IS NOT NULL
     AND (SELECT count(*) = 1
            FROM pg_trigger
           WHERE tgrelid = 'public.purchases'::regclass
             AND NOT tgisinternal
             AND tgfoid = 'public.enforce_purchase_status_update()'::regprocedure)
     AND (SELECT count(*) = 1
            FROM pg_trigger
           WHERE tgrelid = 'public.purchases'::regclass
             AND NOT tgisinternal
             AND tgfoid = 'public.guard_purchase_state_changes()'::regprocedure)
     AND (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.listings'::regclass)
     AND (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.profiles'::regclass)
     AND (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.purchases'::regclass)
     AND EXISTS (
       SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'purchases'
          AND policyname = 'Participants can read purchase requests'
          AND cmd = 'SELECT'
     )
     AND EXISTS (
       SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'purchases'
          AND policyname = 'Buyers can create purchase requests for valid listings'
          AND cmd = 'INSERT'
     )
     AND NOT EXISTS (
       SELECT 1 FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'purchases'
          AND policyname = 'purchase_transition_security_test_update'
     )
     AND (SELECT count(*) = 0 FROM auth.users)
     AND (SELECT count(*) = 1
            FROM pg_trigger t
            JOIN pg_proc p ON p.oid = t.tgfoid
           WHERE t.tgrelid = 'auth.users'::regclass
             AND p.oid = to_regprocedure('public.handle_new_user()')
             AND t.tgtype = 5
             AND t.tgenabled <> 'D')
     AND (SELECT extversion = '1.3.5' FROM pg_extension WHERE extname = 'pgtap')
")"

if [[ "$READY" != t ]]; then
  printf 'Prepared-schema checks failed; refusing to run pgTAP.\n' >&2
  exit 1
fi

TAP_OUTPUT="$(
  PGOPTIONS="${PGOPTIONS:-} -c search_path=public,extensions" \
    psql "$DATABASE_URL" -XqAt -v ON_ERROR_STOP=1 -f "$TEST_FILE" 2>&1
)" || {
  printf '%s\n' "$TAP_OUTPUT" >&2
  exit 1
}

printf '%s\n' "$TAP_OUTPUT"
OK_COUNT="$(grep -Ec '^ok [0-9]+([[:space:]]|$)' <<< "$TAP_OUTPUT" || true)"
if [[ "$OK_COUNT" != 25 || "$TAP_OUTPUT" != *$'1..25'* || "$TAP_OUTPUT" == *$'\nnot ok '* ]]; then
  printf 'pgTAP did not report 25 passing tests.\n' >&2
  exit 1
fi

printf 'All 25 purchase transition security tests passed.\n'
