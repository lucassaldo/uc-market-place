export function normalizeListingPrice(value: string): string | null {
  const raw = value.replace(/^\$\s*/, "").replace(/,/g, "").trim();
  if (!/^\d+(?:\.\d{1,2})?$/.test(raw)) return null;

  const cents = Math.round(Number(raw) * 100);
  if (!Number.isSafeInteger(cents) || cents <= 0) return null;

  return `$${(cents / 100).toFixed(2)}`;
}
