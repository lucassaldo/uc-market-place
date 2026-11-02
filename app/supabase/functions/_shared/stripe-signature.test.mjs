import assert from "node:assert/strict";
import { test } from "node:test";
import { verifyStripeSignature } from "./stripe-signature.ts";

const now = 1_800_000_000_000;
const timestamp = Math.floor(now / 1000);
const payload = '{"id":"evt_test","type":"checkout.session.completed"}';
const secret = "whsec_local_test_secret";

async function signatureFor(body, signedAt = timestamp) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const digest = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(`${signedAt}.${body}`),
  );
  const signature = Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, "0")
  ).join("");

  return `t=${signedAt},v1=${signature}`;
}

test("accepts a matching Stripe signature", async () => {
  assert.equal(
    await verifyStripeSignature(payload, await signatureFor(payload), secret, now),
    true,
  );
});

test("accepts a matching v1 signature among multiple signatures", async () => {
  const valid = await signatureFor(payload);

  assert.equal(
    await verifyStripeSignature(
      payload,
      valid.replace(",v1=", ",v1=invalid,v1="),
      secret,
      now,
    ),
    true,
  );
});

test("rejects a signature when the raw payload changes", async () => {
  const signature = await signatureFor(payload);

  assert.equal(
    await verifyStripeSignature(`${payload} `, signature, secret, now),
    false,
  );
});

test("rejects signatures outside the five-minute tolerance", async () => {
  const staleTimestamp = timestamp - 301;

  assert.equal(
    await verifyStripeSignature(
      payload,
      await signatureFor(payload, staleTimestamp),
      secret,
      now,
    ),
    false,
  );
});

test("rejects malformed or incomplete signature headers", async () => {
  assert.equal(await verifyStripeSignature(payload, "t=invalid,v1=abc", secret, now), false);
  assert.equal(await verifyStripeSignature(payload, `t=${timestamp}.5,v1=abc`, secret, now), false);
  assert.equal(await verifyStripeSignature(payload, `t=${timestamp}`, secret, now), false);
  assert.equal(await verifyStripeSignature(payload, "v1=abc", secret, now), false);
});
