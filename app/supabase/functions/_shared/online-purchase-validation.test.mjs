import assert from "node:assert/strict";
import { test } from "node:test";
import {
  priceInCents,
  verifyPaidCheckoutAmount,
} from "./online-purchase-validation.ts";

const purchase = {
  id: "purchase-1",
  listing_id: 42,
  seller_id: "seller-1",
  price: "$1,234.50",
  payment_method: "online",
  stripe_checkout_session_id: "cs_test_1",
  listing: {
    id: 42,
    seller_id: "seller-1",
    price: "$1,234.50",
  },
};

test("parses valid dollar prices to integer cents", () => {
  assert.equal(priceInCents("$1,234.50"), 123450);
  assert.equal(priceInCents("4"), 400);
  assert.equal(priceInCents("4.5"), 450);
});

test("rejects malformed or non-positive prices", () => {
  assert.equal(priceInCents("4.567"), null);
  assert.equal(priceInCents("0"), null);
  assert.equal(priceInCents("not a price"), null);
});

test("accepts a paid Checkout session matching the purchase and listing", async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () =>
    new Response(JSON.stringify([purchase]), { status: 200 });

  try {
    await verifyPaidCheckoutAmount(
      "https://supabase.test",
      "service-key",
      "purchase-1",
      "42",
      "cs_test_1",
      123450,
      "usd",
    );
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("rejects a Checkout session with a mismatched amount", async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () =>
    new Response(JSON.stringify([purchase]), { status: 200 });

  try {
    await assert.rejects(
      verifyPaidCheckoutAmount(
        "https://supabase.test",
        "service-key",
        "purchase-1",
        "42",
        "cs_test_1",
        123449,
        "usd",
      ),
      /amount does not match/,
    );
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("rejects a listing whose stored price differs from the purchase", async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () =>
    new Response(
      JSON.stringify([{ ...purchase, listing: { ...purchase.listing, price: "$10" } }]),
      { status: 200 },
    );

  try {
    await assert.rejects(
      verifyPaidCheckoutAmount(
        "https://supabase.test",
        "service-key",
        "purchase-1",
        "42",
        "cs_test_1",
        123450,
        "usd",
      ),
      /amount does not match/,
    );
  } finally {
    globalThis.fetch = originalFetch;
  }
});
