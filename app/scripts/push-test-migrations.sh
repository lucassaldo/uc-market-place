#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd -- "$APP_DIR/.." && pwd)"
LEGACY_MIGRATIONS="$REPO_ROOT/supabase/migrations"
APP_MIGRATIONS="$APP_DIR/supabase/migrations"

PROJECT_REF="${UC_MARKET_TEST_PROJECT_REF:-}"
DATABASE_URL="${UC_MARKET_TEST_DATABASE_URL:-}"
if [[ ! "$PROJECT_REF" =~ ^[a-z]{20}$ ]]; then
  printf 'Set UC_MARKET_TEST_PROJECT_REF to the explicit Supabase project ref in secure environment configuration.\n' >&2
  exit 2
fi
if [[ "${UC_MARKET_TEST_PROJECT_NAME:-}" != "uc-market-test" ]]; then
  printf 'Set UC_MARKET_TEST_PROJECT_NAME=uc-market-test in secure environment configuration; refusing an unspecified target.\n' >&2
  exit 2
fi
if [[ -n "$DATABASE_URL" ]]; then
  if ! node -e '
    const u = new URL(process.env.UC_MARKET_TEST_DATABASE_URL);
    const ref = process.env.UC_MARKET_TEST_PROJECT_REF;
    const user = decodeURIComponent(u.username);
    const direct = u.hostname === `db.${ref}.supabase.co`;
    const pooler = /^aws-\d+-[a-z0-9-]+\.pooler\.supabase\.com$/.test(u.hostname)
      && user === `postgres.${ref}`;
    if (u.protocol !== "postgres:" && u.protocol !== "postgresql:") process.exit(1);
    if (!direct && !pooler) process.exit(1);
  ' 2>/dev/null; then
    printf 'Database URL does not identify the explicitly configured uc-market-test project; connection refused.\n' >&2
    exit 2
  fi
  DB_TARGET_ARGS=(--db-url "$DATABASE_URL")
elif [[ -z "${SUPABASE_ACCESS_TOKEN:-}" ]]; then
  printf 'Set SUPABASE_ACCESS_TOKEN through secure environment configuration; never put it in chat or source control.\n' >&2
  exit 2
else
  DB_TARGET_ARGS=(--project-ref "$PROJECT_REF")
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/uc-market-test-migrations.XXXXXX")"
trap 'rm -rf -- "$STAGING_DIR"' EXIT
mkdir -p "$STAGING_DIR/migrations"
cp -- "$APP_DIR/supabase/config.toml" "$STAGING_DIR/config.toml"

mapfile -t MIGRATION_NAMES < <(
  find "$LEGACY_MIGRATIONS" "$APP_MIGRATIONS" -maxdepth 1 -type f -name '*.sql' \
    -printf '%f\n' | sort
)
if [[ ${#MIGRATION_NAMES[@]} -eq 0 ]]; then
  printf 'No SQL migrations found.\n' >&2
  exit 1
fi

declare -A MIGRATION_VERSIONS=()
printf 'Prepared migration order for the isolated test project:\n'
for migration_name in "${MIGRATION_NAMES[@]}"; do
  if [[ ! "$migration_name" =~ ^([0-9]{14})_[A-Za-z0-9_]+\.sql$ ]]; then
    printf 'Invalid migration filename: %s\n' "$migration_name" >&2
    exit 1
  fi
  migration_version="${BASH_REMATCH[1]}"
  if [[ -n "${MIGRATION_VERSIONS[$migration_version]:-}" ]]; then
    printf 'Duplicate migration version %s: %s and %s\n' \
      "$migration_version" "${MIGRATION_VERSIONS[$migration_version]}" "$migration_name" >&2
    exit 1
  fi
  MIGRATION_VERSIONS["$migration_version"]="$migration_name"

  legacy_file="$LEGACY_MIGRATIONS/$migration_name"
  app_file="$APP_MIGRATIONS/$migration_name"
  if [[ -f "$legacy_file" && -f "$app_file" ]]; then
    printf 'Duplicate migration filename: %s\n' "$migration_name" >&2
    exit 1
  elif [[ -f "$legacy_file" ]]; then
    cp -- "$legacy_file" "$STAGING_DIR/migrations/$migration_name"
  elif [[ -f "$app_file" ]]; then
    cp -- "$app_file" "$STAGING_DIR/migrations/$migration_name"
  else
    printf 'Migration disappeared during preparation: %s\n' "$migration_name" >&2
    exit 1
  fi
  printf '  %s\n' "$migration_name"
done

SUPABASE=(npm exec --yes --package=supabase@2.122.0 -- supabase)
"${SUPABASE[@]}" --version
"${SUPABASE[@]}" --workdir "$STAGING_DIR" migration list "${DB_TARGET_ARGS[@]}"
"${SUPABASE[@]}" --workdir "$STAGING_DIR" db push --dry-run --skip-vault "${DB_TARGET_ARGS[@]}"

printf '\nTarget: Supabase project uc-market-test (ref %s); no production target is configured by this script.\n' "$PROJECT_REF"
if [[ "${UC_MARKET_TEST_PREFLIGHT_ONLY:-}" == "yes" ]]; then
  printf 'Preflight-only mode: no migrations were applied.\n'
  exit 0
fi
printf 'The dry run above is read-only. To apply the listed migrations, type exactly:\nAPPLY MIGRATIONS TO %s\n' "$PROJECT_REF"
read -r -p '> ' APPROVAL
if [[ "$APPROVAL" != "APPLY MIGRATIONS TO $PROJECT_REF" ]]; then
  printf 'Authorization did not match; no migration was applied.\n' >&2
  exit 3
fi

"${SUPABASE[@]}" --workdir "$STAGING_DIR" db push --skip-vault "${DB_TARGET_ARGS[@]}"
printf 'Migrations applied to uc-market-test (%s).\n' "$PROJECT_REF"
