# UC Market — Release Checklist

## Already completed (local evidence)

- [x] Static website production build succeeds with Expo.
- [x] TypeScript, lint and `git diff --check` pass in the final verification command.
- [x] Focused price, Checkout, online purchase validation and Stripe signature tests pass (15 total).
- [x] Stripe Checkout remains configured without application fees (0% platform commission).
- [x] Cash receipt confirmation is seller-only in the RPC/UI; direct manual sale marking is blocked.
- [x] Secret scan command checks tracked and unignored source/config/docs, excludes ignored environment files and never prints credential values.
- [x] pgTAP runner requires the exact plan and all 28 passing assertions; its success and failure paths were exercised with a mock `psql` client (not a real database run).
- [x] pgTAP runner checks for an already enabled extension and does not change remote database extensions.
- [x] Added placeholder-only public website and blank Edge Function secret-name templates; the latter is separate from the website build.
- [x] No production deployment, migration, payment or account change was performed.

## Automated verification remaining

- [x] `cd app && npm run verify:release` — PASS; typecheck, lint, web build, **15 focused tests**, secret scan and `git diff --check`.
- [ ] Configure `UC_MARKET_TEST_PROJECT_NAME=uc-market-test` and its explicit project ref securely. In this IPv4-only Codespaces network, also configure `UC_MARKET_TEST_DATABASE_URL` from the test project's IPv4 pooler connection details; the script validates the host and project-specific username without printing the URL. Run `cd app && npm run db:push:test`. It stages timestamped migrations, displays the exact test ref and dry-run, skips Vault changes, then requires one exact typed authorization before applying anything.
- [ ] After reviewed migrations and confirming `pgtap` is already enabled in schema `extensions`, run `cd app && npm run db:test:pgtap` with the same secure `UC_MARKET_TEST_DATABASE_URL`. The connection URL is rejected unless it identifies the configured test ref; pgTAP fixtures roll back in a transaction.
- [ ] Do not report the pgTAP suite as passed until the runner reports all 28 assertions successful.
- [ ] Verify `app/dist` in the chosen hosting provider's preview and confirm HTTPS/auth redirect URLs before public traffic.

## External setup required

- [x] Owner reports the isolated Free Supabase project `uc-market-test` is Healthy and separate from production. Its configured ref is present; direct read-only metadata lookup returned HTTP 403, so the name remains unconfirmed. No project was changed.
- [ ] Ensure Codespaces execution shell can read `UC_MARKET_TEST_PROJECT_NAME=uc-market-test`, explicit `UC_MARKET_TEST_PROJECT_REF`, and the test project's IPv4 pooler `UC_MARKET_TEST_DATABASE_URL` from secure environment configuration. The URL contains a database password; never provide it in chat. To confirm project metadata via the Management API, the existing token needs only project-scoped **Project Settings — Read** (`project_admin_read`) plus visibility into the owning organization.
- [ ] Set website build variables in the host: `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`.
- [ ] Set Edge Function secrets in that isolated Supabase project: `STRIPE_SECRET_KEY`, `SUPABASE_URL`, `SUPABASE_SECRET_KEYS` or `SUPABASE_SERVICE_ROLE_KEY`, and `APP_URL`.
- [ ] For Connect, set `SUPABASE_PUBLISHABLE_KEYS` or `SUPABASE_ANON_KEY`.
- [ ] Create two Stripe sandbox webhook destinations, one for each deployed handler, with the appropriate event mode and distinct signing secrets:
  - `stripe-webhook`: `STRIPE_WEBHOOK_SECRET`
  - `stripe-connect-webhook`: `STRIPE_CONNECT_WEBHOOK_SECRET`
- [ ] Subscribe both destinations to the implemented event set: `checkout.session.completed`, `checkout.session.async_payment_succeeded`, `checkout.session.expired`, `checkout.session.async_payment_failed`.
- [ ] Once all sandbox secrets are in the test project's Edge Function Secrets, set `UC_MARKET_TEST_EDGE_SECRETS_CONFIGURED=yes` only for the deployment shell and run `cd app && npm run functions:deploy:test`.
- [ ] Perform a sandbox-only scenario: seller completes Connect onboarding; buyer requests listing; seller accepts; buyer completes hosted Checkout; confirm signed event changes purchase to `completed` and listing to `Sold`. Separately verify cancel/expiry/failure leaves no completed purchase and permits a retry.
- [ ] For cash, verify the buyer can select cash, only the seller can confirm receipt, and unrelated users cannot complete it; rely on pgTAP for database authorization.
- [ ] Confirm deployed webhook JWT gateway behavior, production migration ledger, host/domain/HTTPS, log monitoring and rollback procedure before release review.

## Production launch approval required

- [ ] Owner approves the exact production Supabase project and reviewed migration plan; do not apply migrations implicitly.
- [ ] Owner configures production secrets and production Stripe endpoints only after sandbox verification and fee/payout responsibilities are confirmed.
- [ ] Owner confirms student eligibility, privacy/marketplace policies, support contact and incident/refund procedures.
- [ ] Owner confirms domain, HTTPS, authentication redirect URLs, monitoring and a tested rollback artifact.
- [ ] Owner explicitly approves public launch. No deploy or real-money operation is authorized by this checklist.
