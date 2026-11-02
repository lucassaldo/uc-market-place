export function priceInCents(value: unknown): number | null {
  const raw = String(value ?? "")
    .replace(/^\$\s*/, "")
    .replace(/,/g, "")
    .trim();

  if (!/^\d+(?:\.\d{1,2})?$/.test(raw)) {
    return null;
  }

  const price = Number(raw);
  const cents = Math.round(price * 100);

  return Number.isSafeInteger(cents) && cents > 0 ? cents : null;
}

type PurchaseRow = {
  id: string | number;
  listing_id: string | number;
  seller_id: string;
  price: string | number;
  payment_method: string;
  stripe_checkout_session_id: string | null;
  listing:
    | {
      id: string | number;
      seller_id: string;
      price: string | number;
    }
    | {
      id: string | number;
      seller_id: string;
      price: string | number;
    }[]
    | null;
};

export async function verifyPaidCheckoutAmount(
  supabaseUrl: string,
  serviceKey: string,
  purchaseId: string,
  listingId: string,
  checkoutSessionId: string,
  amountTotal: unknown,
  currency: unknown,
) {
  if (
    !Number.isSafeInteger(amountTotal) ||
    typeof currency !== "string" ||
    currency.toLowerCase() !== "usd"
  ) {
    throw new Error("Paid Checkout session has an invalid amount or currency");
  }

  const query = new URLSearchParams({
    id: `eq.${purchaseId}`,
    select:
      "id,listing_id,seller_id,price,payment_method,stripe_checkout_session_id,listing:listings(id,seller_id,price)",
  });
  const response = await fetch(
    `${supabaseUrl}/rest/v1/purchases?${query.toString()}`,
    {
      headers: {
        apikey: serviceKey,
        Authorization: `Bearer ${serviceKey}`,
      },
    },
  );
  const responseText = await response.text();

  if (!response.ok) {
    throw new Error(
      `Unable to verify paid purchase (${response.status}): ${responseText}`,
    );
  }

  const rows: PurchaseRow[] = responseText ? JSON.parse(responseText) : [];
  const purchase = rows[0];
  const listing = Array.isArray(purchase?.listing)
    ? purchase.listing[0]
    : purchase?.listing;

  if (
    !purchase ||
    !listing ||
    String(purchase.id) !== purchaseId ||
    String(purchase.listing_id) !== listingId ||
    String(listing.id) !== listingId ||
    String(purchase.seller_id) !== String(listing.seller_id) ||
    purchase.payment_method !== "online" ||
    purchase.stripe_checkout_session_id !== checkoutSessionId
  ) {
    throw new Error("Paid Checkout session does not match the active purchase");
  }

  const purchasePrice = priceInCents(purchase.price);
  const listingPrice = priceInCents(listing.price);

  if (
    purchasePrice === null ||
    listingPrice === null ||
    purchasePrice !== listingPrice ||
    amountTotal !== purchasePrice
  ) {
    throw new Error("Paid Checkout amount does not match the reserved listing");
  }
}
