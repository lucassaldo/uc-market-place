import assert from "node:assert/strict";
import { test } from "node:test";
import { createCheckoutSessionParams } from "./stripe-checkout-session.ts";

const checkoutOptions = {
  appUrl: "https://market.example/",
  purchaseId: "purchase/123",
  listingId: 42,
  listingTitle: "Desk lamp",
  priceInCents: 1599,
  checkoutAttempt: 3,
  stripeAccountId: "acct_test_seller",
};

test("builds USD Checkout with a seller destination and no platform fee", () => {
  const params = createCheckoutSessionParams({
    ...checkoutOptions,
    isDirectChargeAccount: false,
  });

  assert.equal(params.get("line_items[0][price_data][currency]"), "usd");
  assert.equal(params.get("line_items[0][price_data][unit_amount]"), "1599");
  assert.equal(
    params.get("payment_intent_data[transfer_data][destination]"),
    checkoutOptions.stripeAccountId,
  );
  assert.equal(params.has("payment_intent_data[application_fee_amount]"), false);
  assert.equal(params.has("application_fee_amount"), false);
});

test("keeps direct Connect charges on the seller account without destination transfer or fee", () => {
  const params = createCheckoutSessionParams({
    ...checkoutOptions,
    isDirectChargeAccount: true,
  });

  assert.equal(
    params.has("payment_intent_data[transfer_data][destination]"),
    false,
  );
  assert.equal(params.get("metadata[charge_model]"), "direct");
  assert.equal(params.has("payment_intent_data[application_fee_amount]"), false);
});

test("uses the supplied purchase and attempt metadata in Checkout return URLs", () => {
  const params = createCheckoutSessionParams({
    ...checkoutOptions,
    isDirectChargeAccount: false,
  });

  assert.equal(
    params.get("metadata[purchase_id]"),
    String(checkoutOptions.purchaseId),
  );
  assert.equal(params.get("metadata[listing_id]"), "42");
  assert.equal(params.get("metadata[checkout_attempt]"), "3");
  assert.equal(
    params.get("success_url"),
    "https://market.example/?payment=success&purchase_id=purchase%2F123&session_id={CHECKOUT_SESSION_ID}",
  );
  assert.equal(
    params.get("cancel_url"),
    "https://market.example/?payment=cancelled&purchase_id=purchase%2F123",
  );
});
