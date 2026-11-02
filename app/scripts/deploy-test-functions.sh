#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
PROJECT_REF="${UC_MARKET_TEST_PROJECT_REF:-}"

if [[ ! "$PROJECT_REF" =~ ^[a-z]{20}$ \
  || "${UC_MARKET_TEST_PROJECT_NAME:-}" != "uc-market-test" ]]; then
  printf 'Configure UC_MARKET_TEST_PROJECT_REF and UC_MARKET_TEST_PROJECT_NAME=uc-market-test securely before deployment.\n' >&2
  exit 2
fi
if [[ -z "${SUPABASE_ACCESS_TOKEN:-}" ]]; then
  printf 'Set SUPABASE_ACCESS_TOKEN through secure environment configuration.\n' >&2
  exit 2
fi
if [[ "${UC_MARKET_TEST_EDGE_SECRETS_CONFIGURED:-}" != "yes" ]]; then
  printf 'Configure and verify required sandbox Edge Function secrets in the test project Dashboard, then set UC_MARKET_TEST_EDGE_SECRETS_CONFIGURED=yes for this session.\n' >&2
  exit 2
fi

printf 'Deploying only Checkout, Connect onboarding, and Stripe webhook functions to uc-market-test (%s).\n' "$PROJECT_REF"
npm exec --yes --package=supabase@2.122.0 -- supabase \
  --workdir "$APP_DIR/supabase" functions deploy create-connect-account --project-ref "$PROJECT_REF"
npm exec --yes --package=supabase@2.122.0 -- supabase \
  --workdir "$APP_DIR/supabase" functions deploy create-checkout-session --project-ref "$PROJECT_REF"
npm exec --yes --package=supabase@2.122.0 -- supabase \
  --workdir "$APP_DIR/supabase" functions deploy stripe-webhook --project-ref "$PROJECT_REF"
npm exec --yes --package=supabase@2.122.0 -- supabase \
  --workdir "$APP_DIR/supabase" functions deploy stripe-connect-webhook --project-ref "$PROJECT_REF"
