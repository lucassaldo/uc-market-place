# UC Market Website Launch Readiness

## Status

**Not cleared for a production/public pilot yet.** The local web build and TypeScript checks pass, and the existing purchase lifecycle has server-side protections. Production Supabase schema, deployed Edge Function settings, Stripe account behavior, payment liability, and hosting are not independently verified.

## Completed locally

- Restored the marketplace search field to the visible page and added useful empty-result messages.
- Added all existing marketplace categories to listing creation, with responsive, selectable category and status controls.
- Kept the existing mobile single-column listing layout and centered/capped the desktop listing and detail layouts. Increased the interaction area of the two existing payment buttons.
- Added a page title, marketplace description, Open Graph title/description, and theme color to the website head.
- Added explicit `verify_jwt = false` configuration for `stripe-connect-webhook`. Stripe requests are authenticated by the webhook's Stripe signature validation; requiring a Supabase JWT at the gateway would prevent normal Stripe delivery.
- Added repeatable app-local `typecheck` and `build:web` package scripts.

## Changed files

- `app/src/app/index.tsx` — search, empty states, listing form choices, and responsive marketplace/detail layout.
- `app/supabase/config.toml` — Connect webhook gateway JWT setting.
- `app/package.json` — TypeScript and static web build scripts.
- `LAUNCH_READINESS.md` — launch evidence, risks, and next steps.

No SQL migration was edited or applied. No production data, Stripe account, API key, or deployment was touched.

## Validation performed

- `npm --prefix app run typecheck` — **passed** after the responsive and marketplace usability changes.
- `npm --prefix app run build:web` — **passed**; Expo produced the static web export and routes `/`, `/_sitemap`, and `/+not-found` under `app/dist`.
- `npm --prefix app run web -- --port 8081` — **started** at `http://localhost:8081/`; `curl` returned **HTTP 200** and the page included the configured title and description. Expo logged a missing Linux `libatk-1.0.so.0` while attempting to install optional React Native DevTools, but Metro continued to serve the site.
- Parsed `app/package.json` and `app/supabase/config.toml` and checked both webhook JWT settings — **passed**.
- `git diff --check` — **passed**.
- `npm --prefix app run lint` — **blocked** because the existing lint script cannot find `eslint`. No dependency was installed.
- No automated test files or test script were found; no test suite ran. The database lifecycle lives in PostgreSQL RPCs and should be exercised against an isolated staging database rather than modeled as a duplicate client-side test.
- An independent review of the relevant security surfaces returned no code-level vulnerability findings. This is not a production configuration or penetration test.

## Additional local validation (2026-10-22)

- `npm --prefix app run typecheck` — **passed** after adding server-side online payment amount/listing validation and cash confirmation UI handling.
- `npm --prefix app run build:web` — **passed** after those payment changes.
- `node --test app/supabase/functions/_shared/online-purchase-validation.test.mjs` — **5 passed**. These are local unit tests with a stubbed PostgREST response, not Stripe/Supabase integration tests.
- Targeted ESLint for changed payment sources — **passed** (one pre-existing array-style warning in `app/src/app/index.tsx`).
- Full ESLint initially failed because `eslint` was missing. ESLint dependencies are now declared in `app/package.json`; the first full run then reported React Compiler manual-memoization and synchronous-effect hydration errors. Both have since been corrected with explicit stable setter dependencies and `useSyncExternalStore`; full lint must be rerun to verify.
- pgTAP purchase-transition tests — **NOT RUN**. The dedicated local PostgreSQL container was absent; no real Supabase Auth/Storage integration test was performed.
- Stripe TEST Checkout/webhook round-trip — **NOT RUN**. No external test transaction or webhook delivery was attempted.
- Dependency install reported 27 advisories in the resolved tree (6 moderate, 20 high, 1 critical). They have not yet been triaged; do not run a blind audit fix.

## Purchase and payment behavior / remaining risks

- The current flow creates a purchase request, lets the seller accept/reserve it, and then offers online Checkout or in-person payment. Active duplicate requests are constrained in the database. Checkout creation is claimed/idempotent, and Stripe webhook signature verification and purchase/session matching are present.
- Choosing in-person payment moves the purchase to `cash_pending`; it does not start Checkout or mark the purchase paid. The seller's explicit server-authorized confirmation is required before completion.
- Online completion is handled by a server-side RPC after a signed Stripe event reports payment. The payment and cash RPCs check participant ownership and listing state.
- **Live processing-fee responsibility is unverified.** Direct-charge account setup currently requests `fees_collector: "stripe"` and `losses_collector: "stripe"` as separate responsibilities, validates those values, and Checkout does not add a platform application fee. This does not establish that production accounts support the owner's intended seller-borne processing fees. Do not alter either responsibility until the owner and Stripe confirm the requirements and API behavior.
- `app/supabase/config.toml` only affects a deployment that uses that Supabase project directory/configuration. Confirm the deployed Connect webhook has gateway JWT verification disabled and Stripe signature verification enabled; local config validation does not verify deployed state.
- The app currently requires authentication to reach the marketplace. Confirm the intended public browsing and student eligibility policy before launch; no public-data access or campus-domain restriction was introduced here.
- Message/listing/purchase behavior has not been exercised against an isolated Supabase and Stripe test environment in this session.

## SQL migrations requiring review

The repository has eight migrations under the Supabase project directory containing `app/supabase/config.toml`:

1. `app/supabase/migrations/20260924090000_add_stripe_connect.sql`
2. `app/supabase/migrations/20261002000000_profiles_role.sql`
3. `app/supabase/migrations/20261004200000_purchase_lifecycle_admin_moderation.sql`
4. `app/supabase/migrations/20261007151200_fix_purchase_request_listing_lock_rls.sql`
5. `app/supabase/migrations/20261011190000_seller_public_profiles_compat.sql`
6. `app/supabase/migrations/20261011190100_batch_a_final_security_hardening.sql`
7. `app/supabase/migrations/20261011200000_restrict_conversation_updates.sql`
8. `app/supabase/migrations/20261012144600_allow_purchase_checkout_metadata_updates.sql`

There are also four older SQL files in the separate root-level `supabase/migrations/` directory, while the Supabase config is under `app/supabase/`. The intended history and which migrations are already applied to production are unknown. Compare the production migration ledger and schema read-only before deciding whether any migration is required. Do not apply the two directories indiscriminately.

## Environment, Stripe, hosting, and domain requirements

- Use separate Supabase and Stripe environments for local development, staging, and production. Point each website build at only its matching `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`; these are browser-visible configuration, not secrets.
- Keep Supabase service-role/secret keys, `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, and `STRIPE_CONNECT_WEBHOOK_SECRET` only in the matching Supabase Edge Function environment. Never place them in Expo `EXPO_PUBLIC_*` variables, the website bundle, or source control.
- Configure the deployed `stripe-connect-webhook` endpoint with the Connect event destination and its matching Connect signing secret. Keep signature checking enabled in the function. Confirm Checkout completion, asynchronous payment success/failure, and expiration events reach the intended handler. Test delivery and retries only in Stripe Sandbox first.
- Confirm `APP_URL` uses the correct HTTPS website origin so Checkout success/cancel URLs return to the intended site. Confirm seller account readiness and direct-charge behavior in Sandbox without changing financial responsibilities.
- No hosting provider or deployment manifest was found. Select/confirm the provider before launch. Build from the `app/` directory with `npm run build:web` and publish the generated `app/dist/` contents. Configure HTTPS, the production domain and DNS, static 404/fallback behavior appropriate to the host, and any required security headers. Verify the Checkout return query URLs work on the deployed origin.
- Add the final domain to the correct Supabase authentication redirect/site URL configuration, and review the production consent, privacy, student eligibility, moderation/contact, and transaction-dispute policies.

## Safe pilot steps

1. Identify the hosting provider, production domain, and the exact Supabase project directory/environment used by deployment.
2. Read-only compare production migration history and schema with the intended `app/supabase/migrations/` state; resolve the separate legacy root migration directory before proposing any SQL change.
3. Configure an isolated staging Supabase project and Stripe Sandbox environment, then deploy only to staging after reviewing required migrations and secrets.
4. Verify the deployed webhook gateway setting and Stripe signature secrets; test buyer/seller ownership, duplicate requests, Checkout reuse/expiration/retry, webhook idempotency, and cash confirmation in Sandbox.
5. Obtain owner/Stripe confirmation of `fees_collector`, `losses_collector`, platform application fee (0%), and who actually bears processing fees. Keep the separate fee and loss decisions unchanged until confirmed.
6. Validate signup eligibility and the public-browsing policy; complete manual mobile and desktop browser checks for search, categories, listing images/details, messaging, and both payment choices.
7. Configure and test the production hosting/domain/auth redirects, then obtain explicit owner approval before any production migration, Stripe configuration change, or deployment.
