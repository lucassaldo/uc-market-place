import assert from "node:assert/strict";
import { test } from "node:test";
import { normalizeListingPrice } from "./listing-price.ts";

test("normalizes positive prices to two decimal USD", () => {
  assert.equal(normalizeListingPrice("4"), "$4.00");
  assert.equal(normalizeListingPrice("$ 4.5"), "$4.50");
  assert.equal(normalizeListingPrice("1,234.50"), "$1234.50");
});

test("rejects missing, non-positive, malformed, and unsafe prices", () => {
  for (const value of ["", "0", "-2", "1.234", "not a price", "90071992547410"]) {
    assert.equal(normalizeListingPrice(value), null, value);
  }
});
