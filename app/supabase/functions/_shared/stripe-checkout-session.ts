type CheckoutSessionOptions = {
  appUrl: string;
  purchaseId: string | number;
  listingId: string | number;
  listingTitle: string;
  priceInCents: number;
  checkoutAttempt: number;
  stripeAccountId: string;
  isDirectChargeAccount: boolean;
};

export function createCheckoutSessionParams({
  appUrl,
  purchaseId,
  listingId,
  listingTitle,
  priceInCents,
  checkoutAttempt,
  stripeAccountId,
  isDirectChargeAccount,
}: CheckoutSessionOptions) {
  const baseUrl = appUrl.replace(/\/+$/, "");
  const params = new URLSearchParams();
  params.set("mode", "payment");
  params.set("line_items[0][quantity]", "1");
  params.set("line_items[0][price_data][currency]", "usd");
  params.set("line_items[0][price_data][unit_amount]", String(priceInCents));
  params.set("line_items[0][price_data][product_data][name]", listingTitle);

  if (!isDirectChargeAccount) {
    params.set(
      "payment_intent_data[transfer_data][destination]",
      stripeAccountId,
    );
  }

  params.set(
    "success_url",
    `${baseUrl}/?payment=success&purchase_id=${encodeURIComponent(String(purchaseId))}&session_id={CHECKOUT_SESSION_ID}`,
  );
  params.set(
    "cancel_url",
    `${baseUrl}/?payment=cancelled&purchase_id=${encodeURIComponent(String(purchaseId))}`,
  );
  params.set("metadata[purchase_id]", String(purchaseId));
  params.set("metadata[listing_id]", String(listingId));
  params.set("metadata[checkout_attempt]", String(checkoutAttempt));

  if (isDirectChargeAccount) {
    params.set("metadata[charge_model]", "direct");
  }

  return params;
}
