# UC Market — Launch Progress

**Timestamp:** 2026-11-01 — final delivery sprint
**Status:** NOT READY. Test project is user-reported as created; remote migrations, pgTAP, and Stripe TEST integration remain unexecuted.

## Completed and verified

- Existing work was preserved. Earlier local checks passed: five payment-validation unit tests, app TypeScript, full lint, production web build, and `git diff --check`.
- Cash purchase authorization was reviewed; buyer confirmation is rejected and seller-only confirmation is enforced by the RPC. The current pgTAP suite has 28 assertions, including unrelated-participant rejection and a regression case for manual listing sales.
- Active checkout/webhooks were reviewed: server-side amount and listing validation, Stripe signature verification, seller destination handling, session idempotency, and webhook-driven online completion. No Stripe TEST end-to-end session was performed. Active checkout does not set a platform fee.
- The pinned Supabase CLI was obtained through temporary npm execution from the official npm registry. Registry metadata lists the official `supabase/cli` repository, and `npm exec --yes --package=supabase@2.122.0 -- supabase --version` returned `2.122.0`. No package manifest or global install was changed.
- The isolated test runner now uses `supabase start --exclude realtime`; Realtime is not required by these tests. PostgreSQL 17, Auth, Storage, RLS, and pgTAP remain enabled/required.
- Extracted the duplicated Stripe HMAC verifier into `_shared/stripe-signature.ts`, used by both webhook handlers. It retains the five-minute tolerance and constant-time comparison, and rejects non-integer timestamps.
- Added verifier tests for valid signatures, multiple `v1` signatures, payload tampering, expired timestamps, and malformed/incomplete headers.
- `stripe` CLI is present (`stripe version 1.53.0`). Required Stripe secrets were not present in the current process environment; values were not inspected or logged. No Stripe event or payment was attempted.
- Latest storage check: `df -h` shows 3.2 GB free (90% used); `docker system df` shows 7.322 GB images, 746.8 MB containers, 49.14 MB volumes. Do not start Supabase or download images without adequate space.
- Read-only Stripe configuration check: `app/.env` exists and `git check-ignore` confirms it is ignored; `.env.local` and Supabase-local `.env` files checked are absent. File contents were not read. No Stripe values were inspected. Process-level Stripe variables are absent.
- Active Edge Function variables used by Checkout/Connect: `STRIPE_SECRET_KEY`, `SUPABASE_URL`, `SUPABASE_SECRET_KEYS` (preferred) or `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY` / `SUPABASE_PUBLISHABLE_KEY`, and `APP_URL`. Connect onboarding additionally reads `SUPABASE_PUBLISHABLE_KEYS` (plural JSON map) before `SUPABASE_ANON_KEY`.
- Active webhook variables: `STRIPE_WEBHOOK_SECRET` for `stripe-webhook`, `STRIPE_CONNECT_WEBHOOK_SECRET` for `stripe-connect-webhook`, plus `SUPABASE_URL` and `SUPABASE_SECRET_KEYS` or `SUPABASE_SERVICE_ROLE_KEY`.
- Website code does not read a Stripe publishable key: Checkout redirects to Stripe-hosted Checkout. No `pk_test_` variable is needed by current integration. `sk_test_` and webhook signing secrets (`whsec_`) are separate credentials.
- Both webhook handlers exist in source; `app/supabase/config.toml` disables gateway JWT verification for those paths. This does not confirm remote sandbox endpoints exist. No remote project/account was accessed.
- Local environment check: `app/.env` exists and is Git-ignored; contents were not read. Suitable for local, non-production website config, but never place `STRIPE_SECRET_KEY` or webhook signing secrets in an `EXPO_PUBLIC_*` variable or browser-exposed Expo env. Edge Function secrets belong in the sandbox project's Supabase Edge Function Secrets (Dashboard or CLI), not the website `.env`.
- Manual sandbox action: configure `STRIPE_SECRET_KEY` using the sandbox `sk_test_` in Supabase Edge Function Secrets; after creating the corresponding test webhook destinations, set each destination's distinct `whsec_` as `STRIPE_WEBHOOK_SECRET` and `STRIPE_CONNECT_WEBHOOK_SECRET`. Set/confirm `APP_URL` and the Supabase variables there too. Codespaces Secrets are only for tooling running inside Codespaces and are not automatically Supabase Edge Function secrets. Do not store credentials in source control.
- Added `_shared/stripe-checkout-session.ts`, now used by active Checkout, plus tests for USD amount in cents, seller destination transfer, direct-charge routing metadata, purchase metadata and return URLs, and absence of any application fee.
- Environment strategy: Supabase's official [pricing page](https://supabase.com/pricing) states Free includes up to 2 active projects per organization, with free projects pausing after a week inactive. Given the reported single existing production project, a second Free project appears possible without upgrade, subject to the live org limit and owner's authorization. Account capacity was not inspected and no project created. A separate Free organization is unnecessary if the existing org's Free project slot is available; eligibility there remains unverified.
- Local Postgres strategy: `psql` is installed, but `pg_isready` reports no server. The pre-existing PG16 Docker container is stopped; a standalone PostgreSQL would also not provide Supabase Auth/Storage required for the true 26-case suite. No container started.
- Stripe strategy: unit tests cover request parameters and HMAC signature behavior, but cannot prove Stripe API acceptance, connected-account eligibility, event delivery, or database integration. No sandbox credentials/configuration are available in the process environment and no payment or webhook event was attempted.

## Results — prior continuity update

- Prevented an authenticated seller from manually changing an available or pending listing to `Sold`; trusted purchase-completion paths continue to use privileged database functions.
- Removed `Sold` from manual listing status controls while preserving sold-state display and filters.
- Added a pgTAP regression assertion that rejects a seller's direct `Available` → `Sold` update and verifies the listing remains `Available`. The suite plan and assertion count are both 28; the suite itself remains unexecuted because the isolated Supabase environment is blocked by disk capacity.
- Added a tested Checkout parameter builder and wired it into the active Checkout Edge Function.
- Prior checks: TypeScript, lint, web build, and 13 Stripe helper tests passed.

## Current product sprint

- Added profile-name editing with save/loading state and account-switch protection. Existing profile-photo editing remains available.
- Fixed signup UX when email confirmation is enabled: no unauthenticated client-side profile upsert; the user is told to confirm the email and sign in. The authenticated profile loader now reports profile read/create failures instead of silently ignoring them.
- Added client-side listing price normalization for publishing and editing. Non-positive, malformed, excessive-precision, and unsafe values are rejected before uploads/database writes; valid amounts are stored as USD with two decimals.
- Fixed logout to report errors and preserve local session state if Supabase cannot close the session.
- Listing status updates and deletion now verify a row was actually affected, avoiding false local success when RLS or concurrent changes reject the operation. Listing publishing now surfaces profile lookup failures.
- Added pure price-normalization unit tests.
- Added `scripts/verify-release.sh`, `npm run verify:release`, and a local source/config credential scanner that does not read ignored `.env` files or print values.
- Added placeholder-only public website environment template `app/.env.example` and a separate blank Edge Function secret-name template at `app/supabase/edge-functions.secrets.example`.
- Added final handoff documents `app/FINAL_RELEASE_REPORT.md` and `app/RELEASE_CHECKLIST.md`.
- Consolidated final verification `cd app && npm run verify:release` — **passed**: TypeScript, lint, static web build, **15 tests passed / 0 failed**, credential scan, and `git diff --check`.
- Files changed in this sprint: `app/src/app/index.tsx`, `app/src/lib/listing-price.ts`, `app/src/lib/listing-price.test.mjs`, `app/package.json`, `app/scripts/verify-release.sh`, `app/scripts/check-secrets.mjs`, `app/.env.example`, `app/supabase/edge-functions.secrets.example`, the two release handoff documents, and this checkpoint.
- No Docker, Supabase production, remote Stripe, payment, migration, or deployment action was performed.

## Final sandbox integration preparation (2026-11-01)

- Owner reports the isolated Free project `uc-market-test` is Healthy, separate from production and has no migrations. This session did not independently verify it because `UC_MARKET_TEST_PROJECT_REF` and `SUPABASE_ACCESS_TOKEN` are absent; no remote Supabase read or write was made.
- Confirmed the repository has two separate SQL histories. `app/supabase/config.toml` identifies the app Supabase project; its migration folder does not include four older root-level baseline migrations. Neither history created `public.listings` for a new empty project.
- Added `app/supabase/migrations/20260919000000_create_marketplace_base_listing.sql` to create the minimal listings table required by the existing root baseline migrations, without copying production schema/data.
- Prepared `scripts/push-test-migrations.sh`: stages both migration folders in timestamp order into a temporary work directory, uses only explicit `UC_MARKET_TEST_PROJECT_REF` plus required label `uc-market-test`, prints remote migration list and dry-run, then requires one exact typed authorization before `db push`. It never uses an inferred/linked production target.
- Prepared `scripts/run-test-pgtap.sh`: requires the explicit project ref and DB URL in secure environment, verifies the URL host/user identifies that ref, enables pgTAP in the test database, then runs the existing 28 assertions with fixture/policy changes rolled back by the test transaction.
- Prepared `scripts/deploy-test-functions.sh` for only `create-connect-account`, `create-checkout-session`, `stripe-webhook`, and `stripe-connect-webhook`; it requires the test ref, access token, and a manual secret-setup gate.
- Added package commands: `npm run db:push:test`, `npm run db:test:pgtap`, `npm run functions:deploy:test`.
- Current environment check (names only): `UC_MARKET_TEST_PROJECT_REF`, `SUPABASE_ACCESS_TOKEN`, `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, and `STRIPE_CONNECT_WEBHOOK_SECRET` are absent. No credential values were requested, printed, or logged.
- Combined migration staging order is 15 timestamp-sorted SQL files (1 new base, 4 legacy root migrations, 10 app migrations); static plan is 28 assertions / 28 assertion calls.
- `bash -n` passed for all four verification/migration/test/deployment scripts. Consolidated `cd app && npm run verify:release` passed after these changes: TypeScript, lint, web build, 15 unit tests, secret scan, and diff check.
- Owner confirmed secure test-project configuration via the prompt, but the execution environment still reports required target/token configuration incomplete. No remote migration listing or dry-run was attempted, and no migration/function/test was run remotely.
- `npm exec --yes --package=supabase@2.122.0 -- supabase --version` — **2.122.0**. CLI availability is confirmed without starting Docker.
- Stripe sandbox event setup/scenario instructions are in `app/RELEASE_CHECKLIST.md`. No real payment, remote endpoint creation, migration, function deployment, Docker startup, or production access occurred.
- Full `npm run verify:release` remains the latest local application verification.

## Remaining-work inventory

- **A — FIX NOW:** No additional launch-critical local defect was confirmed in the scoped journey review. Previously discovered profile/signup, listing price/status, logout, and false-success handling fixes are in source.
- **B — AUTOMATE NOW:** Complete. `npm run verify:release` is the repeatable local verification command; it does not claim integration coverage.
- **C — EXTERNAL BLOCKER:** Genuine isolated Supabase Auth/Storage/Postgres capacity for 28 pgTAP assertions; Stripe sandbox secret/endpoint setup for a signed Checkout round trip; production migration/hosting/domain/monitoring/rollback verification and owner approval.
- **D — OPTIONAL:** Native app work and other unrequested features are outside this website release.

## pgTAP attempt

- Command: `npm exec --yes --package=supabase@2.122.0 -- bash app/supabase/tests/run-purchase-transition-security.sh --test-only`
- Result: failed before tests. PostgreSQL initialization reported `initdb: error: could not create directory "/var/lib/postgresql/data/pg_wal": No space left on device`, followed by `HealthCheckTimeoutError` for `supabase_db_uc-market-pg-tests`.
- **Historical attempt result: 0 passed, 0 failed, 26 not run.** No pgTAP assertion executed. The current suite has since grown to 28 assertions.
- `df -h / /var/lib/docker` showed 0 bytes available (32 GB filesystem, 100% used). With explicit user approval, removed only four unused official Supabase images downloaded during this attempt: PostgREST v16.5, Edge Runtime v1.77.8, PostgreSQL 17.11.0.006, and Storage API v1.84.19. No containers, volumes, or databases were removed.
- After that targeted cleanup, 3.2 GB was available (90% used), insufficient to safely retry pulling the stack. No retry or additional cleanup was performed.
- The pre-existing stopped PostgreSQL 16 container `uc-market-pg-tests` remains and still references its original volume `6a20e58c549c4e81d3a2037d6fff34d0943a65f02d1e72d48ba6ebcba0c816d1`.

## Other outstanding launch blockers

- Stripe TEST Checkout, Connect onboarding, and signed webhook round-trip remain unverified. Local HMAC tests do not verify Stripe delivery or actual payment integration. Required sandbox credentials/configuration are missing from the current process.
- `npm audit --omit=dev` previously reported 16 advisories (2 low, 11 moderate, 3 high, 0 critical). Main fixes required potentially breaking framework upgrades; no `--force` upgrade was made.
- Production Supabase migration state and deployed secrets/configuration, hosting/domain/HTTPS, error monitoring, rollback, external approvals, and marketplace/privacy policies remain unverified.
- Required Edge Function variable names (values not recorded): `SUPABASE_URL`, `SUPABASE_SECRET_KEYS` or `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY` or `SUPABASE_PUBLISHABLE_KEY`, `STRIPE_SECRET_KEY`, `APP_URL`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_CONNECT_WEBHOOK_SECRET`.

## Files changed in this continuation

- `app/LAUNCH_PROGRESS.md` — current test outcome and resume instructions.
- `app/supabase/tests/run-purchase-transition-security.sh` — excludes optional Realtime and applies the new migration during isolated test preparation.
- `app/supabase/migrations/20261101190000_prevent_manual_listing_sales.sql` — prevents direct listing sale transitions while retaining trusted completion paths.
- `app/src/app/index.tsx` — removes manual `Sold` status controls.
- `app/supabase/tests/purchase_transition_security.test.sql` — current plan 28, including unrelated-participant cash-confirmation and seller direct-sale rejection/state assertions.
- `app/supabase/functions/_shared/stripe-signature.ts` and `.test.mjs` — shared verifier and focused tests.
- `app/supabase/functions/stripe-webhook/index.ts` and `stripe-connect-webhook/index.ts` — use shared verifier.
- `app/supabase/functions/_shared/stripe-checkout-session.ts` and `.test.mjs` — new Checkout parameter builder/tests.
- `app/supabase/functions/create-checkout-session/index.ts` — now uses the tested builder.

## Resume safely

1. Do not start Supabase or download images until disk capacity is adequate; preserve the stopped PostgreSQL 16 volume.
2. In the owner-managed Stripe sandbox, manually create/configure test webhook destinations only with approval; copy each distinct `whsec_` to its matching Supabase sandbox Edge Function secret. Keep `sk_test_` separate. Remote endpoint existence is unconfirmed.
3. If future browser code requires Stripe.js, configure `pk_test_` as a public client key; current hosted Checkout does not consume it.
4. Run the current 28-assertion pgTAP suite only after safe disk capacity is confirmed; do not retry Supabase startup while storage remains constrained.

## Current integration attempt — 2026-11-01

- Secret presence check only (values not read or printed): `UC_MARKET_TEST_PROJECT_REF` and `SUPABASE_ACCESS_TOKEN` are present. `UC_MARKET_TEST_PROJECT_NAME`, `UC_MARKET_TEST_DATABASE_URL`, `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_CONNECT_WEBHOOK_SECRET`, and `UC_MARKET_TEST_EDGE_SECRETS_CONFIGURED` are absent.
- Read-only `GET /v1/projects/{ref}` returned HTTP 403. The project name `uc-market-test` remains owner-reported, not independently confirmed. This is a direct project-detail lookup, not a project-list result.
- Investigated the API response without exposing token data: both `GET /v1/projects/{ref}` and `GET /v1/projects` return HTTP 403, and direct read reports `Missing required permission(s): project_admin_read`. Supabase's PAT docs label the matching least privilege **Project Settings — Read**. No new token or broader access is needed for DB-password-based commands; only scoped project-detail confirmation needs that read permission, project scope, and org visibility.
- The project-list endpoint separately reports `Missing required permission(s): projects_read`. Therefore the two 403s are both permission-denied responses, but they are not both explained by `project_admin_read` alone; project listing also needs its distinct read scope. This does not establish that no other account/org visibility restriction exists.
- Local migration staging printed 15 unique timestamped files in order: base listings table; four legacy schema migrations; then ten app migrations. No duplicate versions were found. SQL review found no table/schema drops, truncation, or data-deleting statements. It did find intentional policy/constraint replacement and foreign-key `ON DELETE CASCADE` relationships; review the target state before applying to any non-empty database.
- The read-only remote migration preview was attempted against the configured ref using the pinned Supabase CLI 2.122.0. The CLI stopped before listing history/dry-run with `DbConfigIpv6Error` because this Codespaces network lacks IPv6. No migration or remote function action occurred. A project-validated `UC_MARKET_TEST_DATABASE_URL` route is now supported for IPv4 pooler connections; it requires Supabase's `aws-<n>-<region>.pooler.supabase.com` host and exact `postgres.<ref>` username. The URL must stay in secure configuration and is never echoed.
- Added unique 14-digit migration-version validation and made all guarded push calls skip Vault updates. The script still requires the exact project label/ref and a typed authorization before any migration apply.
- Active Edge Function secret names were checked against the blank secret template and function source. Stripe sandbox secrets are absent; no values were read. Webhook JWT settings remain disabled only for the two webhook handlers. No function deployment or Stripe event was attempted.
- Fixed `scripts/run-test-pgtap.sh` so `psql` success alone cannot falsely mark pgTAP successful: output is captured, the exact `1..28` plan is required, all 28 `ok` results are counted, and any `not ok`/failure summary fails the runner. Output is printed without connection URL data. Mocked success and failure executions both passed, and the URL/password did not appear in output.
- Made the pgTAP runner strictly read-only before its test transaction: it checks for an already-enabled `pgtap` extension in `extensions` and exits with instructions if missing, rather than issuing `CREATE EXTENSION` against the remote database.
- Existing release verification evidence remains: typecheck, lint, web build, 15 focused unit tests, credential scan and diff check passed before this script-only update. No app/runtime test was repeated. The updated migration script passes `bash -n`; a mismatched DB URL is rejected before remote access; the staged order completes with 15 unique versions. A real IPv4 pooler URL was unavailable, so that connection path is not integration-tested. `git diff --check` is clean for tracked changes, and a separate whitespace scan passed for the touched untracked script/docs.

## Consolidated human actions still required

1. In Codespaces, securely set `UC_MARKET_TEST_PROJECT_NAME=uc-market-test` and the test project's IPv4 pooler `UC_MARKET_TEST_DATABASE_URL` (no values in chat). For API-based project-name confirmation, give the existing token only **Project Settings — Read** (`project_admin_read`) scoped to this project and ensure the caller can see the owning organization. No replacement token is indicated.
2. Run `cd app && npm run db:push:test` with `UC_MARKET_TEST_PREFLIGHT_ONLY=yes`; review the remote ledger and dry-run, then explicitly authorize the test migration apply in a separate run. After review/apply, run `cd app && npm run db:test:pgtap` and require its `28/28` result.
3. Configure test-project Stripe/Supabase Edge Function secrets and two distinct Stripe test webhook secrets, set the deployment gate, deploy only test functions, and run Checkout/Connect/cancel/failure scenarios. No real payment.
4. Before launch, independently verify production schema/ledger, hosting/HTTPS, monitoring/rollback and policies; obtain explicit owner approval. Do not launch or route real payments before those checks.

## Supabase unblock follow-up — 2026-11-01 22:30 UTC

- Current presence-only check: configured project ref and `SUPABASE_ACCESS_TOKEN` are present; `UC_MARKET_TEST_PROJECT_NAME`, `UC_MARKET_TEST_DATABASE_URL`, `SUPABASE_DB_PASSWORD`, `PGPASSWORD`, `SUPABASE_DB_URL`, and `DATABASE_URL` are absent. Ref format is valid. No values were printed.
- Rechecked only read endpoints. `GET /v1/projects/{ref}` returns HTTP 403 with `Missing required permission(s): project_admin_read`; `GET /v1/projects` returns HTTP 403 with `Missing required permission(s): projects_read`. Thus both responses are explicitly permission denials, but the list endpoint is not blocked solely by `project_admin_read`. This does not rule out org-visibility restrictions after the missing scopes are granted.
- Supabase PAT documentation maps `project_admin_read` to **Project Settings — Read**. For confirmation by direct ref, this is the only identified scope to add to the existing token, scoped to the test project; no write permission or replacement token is indicated. Project enumeration separately needs `projects_read`; it is not needed for direct project lookup.
- Neither endpoint returned project metadata, so `uc-market-test` is not independently confirmed by the Management API in this environment. The configured ref is present and syntactically valid; owner-provided project name remains the target label.
- No IPv4 database URL is available in process/configuration, so no remote DB connection, migration ledger query, dry-run, or pgTAP execution can run yet. The last project-ref CLI preview failed on IPv6 before ledger access. No remote write was attempted.
- pgTAP runner now verifies the extension exists in `extensions` without enabling/creating it. Mock psql tests passed for 28/28, one failed assertion, missing extension, and URL/password redaction. These are runner-control tests only; zero real DB assertions ran.
- Current local database remains unavailable (`pg_isready`: no response); Docker has only 3.4 GB free. No container was started.

**Minimum for remote read-only preflight:** securely inject `UC_MARKET_TEST_PROJECT_NAME=uc-market-test` and the test project's IPv4 pooler `UC_MARKET_TEST_DATABASE_URL` into Codespaces. Then run the migration script with `UC_MARKET_TEST_PREFLIGHT_ONLY=yes`. Independent name confirmation through the API additionally needs `project_admin_read`; to list all projects instead requires `projects_read`. Actual migration apply remains separately gated by explicit typed authorization.

## Session checkpoint — 2026-11-02

**Status:** local integration work is preserved in the current workspace; production release is still not ready. No tests, migrations, deployments, payments, or remote changes were run during this checkpoint.

### Completed and preserved

- Checkout, Stripe webhook, listing UI, price helper, Supabase migration, SQL security tests, test/deployment scripts, configuration templates, release documentation, and their related dependency changes are present in the working tree.
- A local credential-pattern review was performed before staging. Ignored environment files were not opened, and credential values were not printed. Blank/example templates and test-only placeholders are distinguishable from credentials.
- This checkpoint records the current state; safe source, tests, migrations, configuration examples, and documentation are being committed on the current `main` branch.

### Blockers

- The test PostgreSQL connection is still failing authentication. This was reported for this checkpoint; the connection was not retried or investigated, and no credentials are recorded here.
- Isolated database security assertions and Stripe sandbox end-to-end verification remain incomplete. Production readiness and approvals remain outstanding as described above.

### Intentionally not staged

- Supabase `.temp` directories contain local connection/project metadata, including a connection URL; they are excluded from source control.
- `.expo` contains local development state/logs and is excluded from this checkpoint.
- Existing ignored `.env` files remain local and were not read or staged.
- An untracked file with an anomalous name is retained in the workspace but excluded pending identification.

### Next steps

1. Resume database testing only after the test connection can authenticate using secure configuration; do not put credentials in source control or chat.
2. Run the existing isolated pgTAP workflow and require all 28 assertions to pass.
3. Complete the authorized Stripe sandbox scenarios and production-readiness checks before any release.
4. Review the intentionally unstaged local artifacts before deleting or replacing the Codespace.