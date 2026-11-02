# UC Market — Final Release Report

**Decision: NOT READY FOR PRODUCTION RELEASE.** Local code and static build checks pass; isolated database security tests and Stripe sandbox end-to-end are not verified.

## Verified functionality

- Website authentication/session flow, campus profile, listing management and browse/search/favorites are present.
- Purchase requests, seller acceptance/decline, messaging, seller-only cash confirmation, Connect onboarding, hosted Checkout and signed webhook handlers are implemented.
- Checkout amount/listing validation and trusted webhook-to-database completion are covered by focused local tests. No application fee is configured; platform commission remains 0%.
- Listings can no longer be marked `Sold` manually by a seller; trusted purchase completion remains responsible for sale status.

These are source/code and local test findings, not a live-service acceptance test.

## Changes in final delivery sprint

- Added `scripts/verify-release.sh` and `npm run verify:release` to run the app typecheck, lint, static web build, focused unit tests, credential exposure scan and whitespace check.
- Added a credential scanner that reports file paths only and does not read ignored `.env` files.
- Added a public website `.env.example` and a separate blank Edge Function secret-name template; neither contains credentials.
- Added an initial listings-table migration after confirming none of the existing migration files creates `public.listings`.
- Added guarded scripts to stage both repository migration histories by unique timestamp, display the exact explicit test project ref and dry-run, require a single exact-string authorization before applying remote migrations, run the 28 pgTAP assertions against a ref-validated test DB URL, and deploy only the four payment-related functions to the configured test ref. Migration pushes skip Vault changes. The push script accepts a ref-validated IPv4 pooler DB URL for IPv4-only environments.
- The staged order is 15 migrations: the new base listing migration, four root legacy migrations, then the ten existing app migrations. Original migration files remain in place.
- Prepared this report and [RELEASE_CHECKLIST.md](./RELEASE_CHECKLIST.md).
- The owner reports `uc-market-test` is Healthy, Free, separate from production, and has no migrations. The direct metadata lookup was attempted in this session but returned HTTP 403, so those claims and the project name remain unverified.
- Current process configuration check (names only): `UC_MARKET_TEST_PROJECT_REF` and `SUPABASE_ACCESS_TOKEN` are present; `UC_MARKET_TEST_PROJECT_NAME`, `UC_MARKET_TEST_DATABASE_URL`, and Stripe sandbox secrets are absent. The ref syntax is valid (20 lowercase letters). No credential value was printed or requested.
- Both direct project lookup and project listing returned HTTP 403. The direct response identifies the missing permission as `project_admin_read`, which Supabase's PAT documentation maps to **Project Settings — Read**. Keep the existing token; if the project label must be independently verified by API, scope this read permission to the test project and ensure org visibility. Database-password-based commands can use the separate explicit IPv4 pooler URL without Management API token permissions.
- The project-list response separately names `projects_read`; therefore the 403s are permission-related, but cannot both be attributed exclusively to `project_admin_read`. The project-list probe requires its distinct read permission, and org visibility may also matter.
- Latest environment check: the project ref and access token are present, but project label and all recognized database URL/password variables are absent. The ref syntax is valid. Neither endpoint returned project details, so the project name remains owner-reported, not independently confirmed.
- The remote migration preview reached the CLI but stopped because this network does not support IPv6; no migration list or dry-run completed. The DB URL route now strictly checks the official Supabase pooler hostname shape and exact `postgres.<ref>` username.
- Fixed the pgTAP runner's prior false-positive risk: it now requires a `1..28` plan, exactly 28 `ok` assertions and no failure output. Both mocked success/failure paths passed without printing the test URL/password.
- No remote resources, payments, secrets, migrations or deployment were changed in this session.

## Verification evidence

Run from `app/`:

```sh
npm run verify:release
```

Final run in this session:

- `npm run typecheck` — PASS.
- `npm run lint` — PASS.
- `npm run build:web` — PASS; static Expo web export generated.
- `node --experimental-strip-types --test src/lib/listing-price.test.mjs supabase/functions/_shared/*.test.mjs` — **15 passed, 0 failed**.
- Static credential exposure scan — PASS (see final run).
- `git diff --check` — PASS.
- `bash -n` on all prepared test/deploy scripts — PASS; migration staging lists 15 unique versions in order.
- pgTAP result gate — PASS in simulated cases: accepts exact 28/28 success, rejects a failed assertion, and does not print the database URL. The real 28 assertions have not run.
- The pgTAP runner now only checks whether pgTAP is already enabled in schema `extensions`; it does not create extensions or otherwise prepare/mutate the remote database.
- Mock pgTAP checks passed for exact 28/28 output, a failed assertion, missing extension, and database URL redaction. These did not connect to Supabase or execute assertions.
- Both remote DB scripts reject a mismatched project URL before invoking network access.
- Migration/pgTAP/deploy scripts — prepared, not executed remotely. The test label and database URL are absent from this shell; the ref and access token are present but API calls require the missing `project_admin_read` permission for project metadata.

The focused tests include pure price validation, mocked Supabase purchase validation, Checkout parameter construction, and Stripe signature verification. They do not emulate Stripe delivery or Supabase Auth/RLS.

## Critical risks and blockers

- The 28 pgTAP purchase transition assertions have **not run** in a genuine isolated Supabase Auth/Postgres/Storage environment. The previous local Supabase startup failed for lack of disk space; this sprint did not retry it. A remote test DB runner is prepared but requires explicit target and connection URL configuration.
- Stripe Checkout, Connect eligibility, cancellation/failure events and signed webhook delivery have **not run end to end** against the sandbox.
- Production migration ledger/schema, deployed Edge Function versions/secrets, host/domain/HTTPS, monitoring and rollback are unverified.
- Earlier `npm audit --omit=dev` reported 16 advisories (2 low, 11 moderate, 3 high, 0 critical); they were not re-audited or force-upgraded in this delivery.
- No production host/provider or domain configuration was found in the app deployment files; `app/dist` is a static export, not a deployment.

## Payment security status

Local controls preserve zero platform fee, server-validated amount/currency/listing, seller Connect routing, timestamped signature validation, webhook-only completion, and seller-only cash confirmation. Local unit coverage passes. **Real sandbox payment and webhook integrity remain unverified.**

Webhook handlers process:

- `checkout.session.completed`
- `checkout.session.async_payment_succeeded`
- `checkout.session.expired`
- `checkout.session.async_payment_failed`

Configure each handler against its matching Stripe sandbox endpoint and distinct signing secret. Do not use the same signing secret by assumption.

## Database security status

RLS/RPC protections and migrations exist in source, and the 28-assertion pgTAP suite is structurally counted. **Database security is not verified until those assertions pass against isolated Supabase with real Auth behavior.** Production schema/migration state was not queried or changed.

## Deployment readiness and required configuration

Website build variables (public browser configuration):

- `EXPO_PUBLIC_SUPABASE_URL`
- `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`

Supabase Edge Function secrets for Checkout/Connect:

- `STRIPE_SECRET_KEY` (sandbox key for sandbox only)
- `SUPABASE_URL`
- `SUPABASE_SECRET_KEYS` or `SUPABASE_SERVICE_ROLE_KEY`
- `APP_URL`
- Connect authentication additionally needs `SUPABASE_PUBLISHABLE_KEYS` or `SUPABASE_ANON_KEY`

Webhook-specific Edge Function secrets:

- `STRIPE_WEBHOOK_SECRET` for `stripe-webhook`
- `STRIPE_CONNECT_WEBHOOK_SECRET` for `stripe-connect-webhook`

The two `whsec_` signing secrets are distinct from `STRIPE_SECRET_KEY`. Never put secret keys in Expo `EXPO_PUBLIC_*` variables, source control, or this report.

Minimum human actions:

1. Securely configure `UC_MARKET_TEST_PROJECT_NAME=uc-market-test` and the test project's IPv4 pooler `UC_MARKET_TEST_DATABASE_URL` in Codespaces; never share the URL/password. For direct project-name API confirmation, grant the existing token only Project Settings — Read (`project_admin_read`) scoped to this project with org visibility. Project listing separately requires `projects_read` and is unnecessary for direct-ref lookup.
2. Run the migration preflight and review the remote ledger/dry-run before explicitly authorizing the test apply; then run pgTAP and require 28/28. Configure test-only Stripe/Supabase function secrets and distinct webhook signing secrets, deploy only test functions, and complete sandbox Checkout/Connect/cancel/failure scenarios.
3. Before public launch or real payments, have the owner verify production schema/ledger, hosting/HTTPS, monitoring/rollback and policies, then explicitly approve launch.

Until then, do not launch publicly or route real payments.
