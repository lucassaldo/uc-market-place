#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
PROJECT_REF="${UC_MARKET_TEST_PROJECT_REF:-}"
DATABASE_URL="${UC_MARKET_TEST_DATABASE_URL:-}"

if [[ ! "$PROJECT_REF" =~ ^[a-z]{20}$ \
  || "${UC_MARKET_TEST_PROJECT_NAME:-}" != "uc-market-test" ]]; then
  printf 'Configure UC_MARKET_TEST_PROJECT_REF and UC_MARKET_TEST_PROJECT_NAME=uc-market-test securely before running remote pgTAP.\n' >&2
  exit 2
fi
if [[ -z "$DATABASE_URL" ]]; then
  printf 'Set UC_MARKET_TEST_DATABASE_URL from the uc-market-test Dashboard connection details in secure environment configuration.\n' >&2
  exit 2
fi
if ! command -v psql >/dev/null 2>&1; then
  printf 'psql is required; no database connection was attempted.\n' >&2
  exit 2
fi
if [[ ! -s "$APP_DIR/supabase/tests/purchase_transition_security.test.sql" ]]; then
  printf 'The purchase transition pgTAP test file is missing.\n' >&2
  exit 1
fi

mapfile -d '' -t DATABASE_CONFIG < <(node -e '
  try {
    const raw = process.env.UC_MARKET_TEST_DATABASE_URL;
    const u = new URL(raw);
    const ref = process.env.UC_MARKET_TEST_PROJECT_REF;
    const user = decodeURIComponent(u.username);
    const password = decodeURIComponent(u.password);
    const authority = raw.match(/^[a-z][a-z0-9+.-]*:\/\/([^/?#]*)/i)?.[1] ?? "";
    const userInfo = authority.slice(0, authority.lastIndexOf("@"));
    const rawPassword = userInfo.slice(userInfo.indexOf(":") + 1);
    const direct = u.hostname === `db.${ref}.supabase.co` && user === "postgres";
    const pooler = /^aws-\d+-[a-z0-9-]+\.pooler\.supabase\.com$/.test(u.hostname)
      && user === `postgres.${ref}`;
    const sslmode = u.searchParams.get("sslmode") || "require";
    if (!/^[a-z]{20}$/.test(ref)
      || !["postgres:", "postgresql:"].includes(u.protocol)
      || (!direct && !pooler)
      || Number(u.port || 5432) !== 5432
      || u.pathname !== "/postgres"
      || u.hash
      || !password
      || password.includes("\0")
      || !userInfo.includes(":")
      || /%(?![0-9a-f]{2})/i.test(rawPassword)
      || /[/?#@]/.test(rawPassword)
      || !["require", "verify-ca", "verify-full"].includes(sslmode)) process.exit(2);
    process.stdout.write([
      u.hostname,
      u.port || "5432",
      user,
      password,
      decodeURIComponent(u.pathname.slice(1)),
      sslmode,
    ].join("\0") + "\0");
  } catch {
    process.exit(2);
  }
' 2>/dev/null)
if [[ ${#DATABASE_CONFIG[@]} -ne 6 ]]; then
  printf 'Database URL does not identify the explicitly configured uc-market-test project; connection refused.\n' >&2
  exit 2
fi

printf 'Target: Supabase project uc-market-test (%s). The pgTAP transaction rolls back its fixture data and temporary policy changes.\n' "$PROJECT_REF"
export PGHOST="${DATABASE_CONFIG[0]}"
export PGPORT="${DATABASE_CONFIG[1]}"
export PGUSER="${DATABASE_CONFIG[2]}"
export PGPASSWORD="${DATABASE_CONFIG[3]}"
export PGDATABASE="${DATABASE_CONFIG[4]}"
export PGSSLMODE="${DATABASE_CONFIG[5]}"
export PGCONNECT_TIMEOUT=8
export PGAPPNAME=uc-market-test-pgtap
EXTENSION_RESULT=$(
  PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=5000' \
    psql -X -w -v ON_ERROR_STOP=1 -At \
    -c "select 1 from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'pgtap' and n.nspname = 'extensions'"
) || {
  printf 'Read-only connection to the configured test database failed; no pgTAP assertions were run.\n' >&2
  exit 1
}
if [[ "$EXTENSION_RESULT" != "1" ]]; then
  printf 'pgTAP is not already enabled in the extensions schema. Enable it through the test project Dashboard after approval; this runner will not modify database extensions.\n' >&2
  exit 2
fi
TAP_OUTPUT="$(mktemp "${TMPDIR:-/tmp}/uc-market-pgtap.XXXXXX")"
trap 'rm -f -- "$TAP_OUTPUT"' EXIT
{
  printf 'set search_path = public, extensions;\n'
  cat -- "$APP_DIR/supabase/tests/purchase_transition_security.test.sql"
} | PGOPTIONS='-c statement_timeout=30000' \
  psql -X -w -v ON_ERROR_STOP=1 -At >"$TAP_OUTPUT" || {
  cat -- "$TAP_OUTPUT"
  printf 'pgTAP execution failed before completing the test script.\n' >&2
  exit 1
}

cat -- "$TAP_OUTPUT"
passed_count="$(grep -cE '^ok [0-9]+([[:space:]]|$)' "$TAP_OUTPUT" || true)"
if [[ "$passed_count" != "28" ]] \
  || ! grep -Fxq '1..28' "$TAP_OUTPUT" \
  || grep -qE '^not ok [0-9]+([[:space:]]|$)|^# Looks like you failed' "$TAP_OUTPUT"; then
  printf 'pgTAP did not pass all 28 planned assertions (reported %s passing). Do not treat this run as verified.\n' \
    "$passed_count" >&2
  exit 1
fi

printf 'pgTAP passed: %s/28 assertions.\n' "$passed_count"
