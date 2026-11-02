#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd -- "$APP_DIR/.." && pwd)"

cd "$APP_DIR"
npm run typecheck
npm run lint
npm run build:web
node --experimental-strip-types --test \
  src/lib/listing-price.test.mjs \
  supabase/functions/_shared/*.test.mjs
node scripts/check-secrets.mjs
git -C "$REPO_ROOT" diff --check
