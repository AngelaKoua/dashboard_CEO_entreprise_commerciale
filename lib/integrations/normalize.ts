// =============================================================================
// Normalisation des commandes importées (CSV, webhook) — fonctions pures, testées.
// Chaque source a ses colonnes, formats et statuts : on les ramène au modèle
// commun (statuts normalisés, montants numériques, dates ISO).
// =============================================================================

export const ORDER_FIELDS = [
  "external_id",
  "ordered_at",
  "status",
  "payment_status",
  "total_amount",
  "currency",
  "market",
  "channel",
  "customer_name",
  "customer_phone",
  "customer_city",
  "product_sku",
  "product_name",
  "quantity",
  "unit_price",
  "shipping_fee",
  "delivered_at",
] as const;

export type OrderField = (typeof ORDER_FIELDS)[number];

/** Taille maximale d'un lot d'import envoyé par le navigateur (le fichier est découpé côté client). */
export const IMPORT_BATCH_SIZE = 300;
export const REQUIRED_FIELDS: OrderField[] = ["external_id", "ordered_at"];

/** Correspondance champ → index de colonne (null = non mappé). */
export type ColumnMapping = Partial<Record<OrderField, number | null>>;

export type OrderStatus = "pending" | "confirmed" | "shipped" | "delivered" | "returned" | "cancelled";
export type PaymentStatus = "unpaid" | "partially_paid" | "paid" | "refunded";

export interface StatusMapping {
  source_status: string;
  order_status: OrderStatus | null;
  payment_status: PaymentStatus | null;
  counts_as_contact_attempt: boolean;
}

export interface NormalizedOrder {
  external_id: string;
  ordered_at: string;
  status: OrderStatus;
  payment_status: PaymentStatus;
  contact_attempt: boolean;
  source_status: string | null;
  total_amount: number | null;
  currency: string | null;
  market: string | null;
  channel: string | null;
  customer: { name: string | null; phone: string | null; city: string | null } | null;
  item: { sku: string | null; name: string | null; quantity: number; unit_price: number | null } | null;
  shipping_fee: number;
  delivered_at: string | null;
}

export type NormalizeResult = { ok: true; order: NormalizedOrder } | { ok: false; error: string };

// -----------------------------------------------------------------------------
// Détection automatique des colonnes
// -----------------------------------------------------------------------------
const SYNONYMS: Record<OrderField, string[]> = {
  external_id: ["order id", "order number", "order no", "numero", "numero commande", "n commande", "id commande", "commande", "reference", "ref commande", "order", "id"],
  ordered_at: ["order date", "date commande", "date de commande", "created at", "date creation", "date", "created"],
  status: ["status", "statut", "etat", "order status", "statut commande", "shipping status", "statut livraison"],
  payment_status: ["payment status", "statut paiement", "paiement", "payment", "paid"],
  total_amount: ["total", "total amount", "amount", "montant", "montant total", "total price", "prix total", "total ttc", "grand total"],
  currency: ["currency", "devise", "monnaie"],
  market: ["market", "marche", "country", "pays", "region", "store", "magasin", "boutique"],
  channel: ["channel", "canal", "source", "utm source", "origine", "campaign source"],
  customer_name: ["customer", "customer name", "client", "nom client", "nom", "name", "full name"],
  customer_phone: ["phone", "telephone", "tel", "mobile", "customer phone", "numero telephone"],
  customer_city: ["city", "ville", "localite", "customer city"],
  product_sku: ["sku", "product sku", "ref produit", "reference produit", "code produit", "product code"],
  product_name: ["product", "produit", "product name", "nom produit", "article", "item"],
  quantity: ["quantity", "qty", "quantite", "qte", "units"],
  unit_price: ["unit price", "prix unitaire", "price", "prix", "pu"],
  shipping_fee: ["shipping", "shipping fee", "frais de livraison", "livraison", "delivery fee"],
  delivered_at: ["delivered at", "delivery date", "date livraison", "date de livraison", "livre le"],
};

export function normalizeHeader(h: string): string {
  return h
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

/** Propose une correspondance : correspondance exacte d'abord, puis inclusion. */
export function guessMapping(headers: string[]): ColumnMapping {
  const norm = headers.map(normalizeHeader);
  const used = new Set<number>();
  const mapping: ColumnMapping = {};
  const assign = (field: OrderField, idx: number) => {
    mapping[field] = idx;
    used.add(idx);
  };
  // Passe 1 : égalité stricte, dans l'ordre de priorité des synonymes
  for (const field of ORDER_FIELDS) {
    for (const syn of SYNONYMS[field]) {
      const idx = norm.findIndex((h, i) => !used.has(i) && h === syn);
      if (idx >= 0) {
        assign(field, idx);
        break;
      }
    }
  }
  // Passe 2 : l'en-tête contient un synonyme (synonymes de 4+ caractères pour éviter les faux positifs)
  for (const field of ORDER_FIELDS) {
    if (mapping[field] != null) continue;
    for (const syn of SYNONYMS[field].filter((s) => s.length >= 4)) {
      const idx = norm.findIndex((h, i) => !used.has(i) && h.includes(syn));
      if (idx >= 0) {
        assign(field, idx);
        break;
      }
    }
  }
  return mapping;
}

// -----------------------------------------------------------------------------
// Montants et dates
// -----------------------------------------------------------------------------

/** "1 234,50 €" · "1,234.50" · "12 500 FCFA" · "-45" → nombre ; null si illisible. */
export function parseAmount(raw: string | number | null | undefined): number | null {
  if (raw == null) return null;
  if (typeof raw === "number") return Number.isFinite(raw) ? raw : null;
  let s = raw.trim().replace(/[\s  ']/g, "").replace(/[^\d.,-]/g, "");
  if (!s || !/\d/.test(s)) return null;
  const lastComma = s.lastIndexOf(",");
  const lastDot = s.lastIndexOf(".");
  if (lastComma > -1 && lastDot > -1) {
    // Le dernier séparateur est le séparateur décimal
    s = lastComma > lastDot ? s.replace(/\./g, "").replace(",", ".") : s.replace(/,/g, "");
  } else if (lastComma > -1) {
    // "1,234" (milliers) vs "12,5" (décimale) : 3 chiffres après une virgule unique = milliers
    const decimals = s.length - lastComma - 1;
    s = (s.match(/,/g)?.length ?? 0) > 1 || decimals === 3 ? s.replace(/,/g, "") : s.replace(",", ".");
  } else if ((s.match(/\./g)?.length ?? 0) > 1) {
    s = s.replace(/\./g, "");
  }
  const n = Number(s);
  return Number.isFinite(n) ? n : null;
}

/**
 * Dates acceptées : ISO 8601, "YYYY-MM-DD HH:mm[:ss]", "DD/MM/YYYY [HH:mm]" (jour
 * en premier par défaut, inversé si l'ambiguïté est levée), "DD.MM.YYYY".
 * Sans fuseau explicite, l'heure est interprétée en UTC ; sans heure, midi UTC.
 */
export function parseDate(raw: string | null | undefined, dayFirst = true): string | null {
  if (!raw) return null;
  const s = raw.trim();
  if (!s) return null;

  const iso = s.match(/^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?(Z|[+-]\d{2}:?\d{2})?$/);
  if (iso) {
    const [, y, mo, d, h, mi, sec, tz] = iso;
    const time = h ? `${h}:${mi}:${sec ?? "00"}` : "12:00:00";
    const zone = tz ? (tz === "Z" ? "Z" : tz.length === 5 ? `${tz.slice(0, 3)}:${tz.slice(3)}` : tz) : "Z";
    const date = new Date(`${y}-${mo}-${d}T${time}${zone}`);
    return Number.isNaN(date.getTime()) ? null : date.toISOString();
  }

  const dmy = s.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?$/);
  if (dmy) {
    const [, a, b, yRaw, h, mi, sec] = dmy;
    let day = Number(a);
    let month = Number(b);
    if (!dayFirst || month > 12) [day, month] = [month, day];
    if (day > 12 && month > 12) return null;
    if (month > 12 && day <= 12) [day, month] = [month, day];
    const year = yRaw.length === 2 ? 2000 + Number(yRaw) : Number(yRaw);
    const date = new Date(Date.UTC(year, month - 1, day, h ? Number(h) : 12, mi ? Number(mi) : 0, sec ? Number(sec) : 0));
    if (date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return null;
    return date.toISOString();
  }

  const fallback = new Date(s);
  return Number.isNaN(fallback.getTime()) ? null : fallback.toISOString();
}

// -----------------------------------------------------------------------------
// Statuts
// -----------------------------------------------------------------------------
const plain = (s: string) =>
  s
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .trim();

/**
 * Traduit un statut source. Priorité aux correspondances configurées pour la
 * source (table status_mappings), sinon heuristique multilingue FR/EN.
 */
export function mapStatus(
  source: string | null | undefined,
  mappings: StatusMapping[] = [],
): { status: OrderStatus; payment: PaymentStatus | null; contactAttempt: boolean } {
  const raw = (source ?? "").trim();
  const key = plain(raw);
  const explicit = mappings.find((m) => plain(m.source_status) === key);
  if (explicit) {
    return {
      status: explicit.order_status ?? "pending",
      payment: explicit.payment_status,
      contactAttempt: explicit.counts_as_contact_attempt,
    };
  }
  if (!key) return { status: "pending", payment: null, contactAttempt: false };

  const has = (...words: string[]) => words.some((w) => key.includes(w));
  if (has("injoignable", "unreach", "no answer", "pas de reponse", "repondeur", "rappeler", "call back")) {
    return { status: "pending", payment: null, contactAttempt: true };
  }
  if (has("rembours", "refund")) return { status: "returned", payment: "refunded", contactAttempt: false };
  if (has("retour", "return", "refus", "rejected", "echec", "failed", "undeliver", "non livre")) {
    return { status: "returned", payment: null, contactAttempt: false };
  }
  if (has("annul", "cancel", "void", "expire", "doublon", "duplicate", "faux")) {
    return { status: "cancelled", payment: null, contactAttempt: false };
  }
  if (has("en livraison", "en cours de livraison", "in transit", "transit", "out for delivery", "expedi", "shipped", "dispatch", "en route", "remis au transporteur")) {
    return { status: "shipped", payment: null, contactAttempt: false };
  }
  if (has("livr", "deliver", "complete", "termine", "encaiss", "fulfilled")) {
    return { status: "delivered", payment: null, contactAttempt: false };
  }
  if (has("paid", "paye")) return { status: "delivered", payment: "paid", contactAttempt: false };
  if (has("confirm", "valid", "accept", "processing", "en preparation", "a expedier")) {
    return { status: "confirmed", payment: null, contactAttempt: false };
  }
  return { status: "pending", payment: null, contactAttempt: false };
}

function mapPayment(raw: string | null): PaymentStatus | null {
  if (!raw) return null;
  const k = plain(raw);
  if (!k) return null;
  if (k.includes("rembours") || k.includes("refund")) return "refunded";
  if (k.includes("partiel") || k.includes("partial")) return "partially_paid";
  if (k.includes("non") || k.includes("unpaid") || k.includes("pending") || k.includes("attente") || k === "no" || k === "false") return "unpaid";
  if (k.includes("pay") || k.includes("paid") || k.includes("encaiss") || k === "yes" || k === "oui" || k === "true") return "paid";
  return null;
}

// -----------------------------------------------------------------------------
// Ligne → commande normalisée
// -----------------------------------------------------------------------------
export interface NormalizeOptions {
  mappings?: StatusMapping[];
  dayFirst?: boolean;
}

/** Normalise une ligne exprimée comme objet { champ: valeur } (webhook) ou via un mapping (CSV). */
export function normalizeRecord(get: (field: OrderField) => string | null, opts: NormalizeOptions = {}): NormalizeResult {
  const val = (f: OrderField) => {
    const v = get(f);
    return v == null || String(v).trim() === "" ? null : String(v).trim();
  };

  const external_id = val("external_id");
  if (!external_id) return { ok: false, error: "missing_external_id" };
  if (external_id.length > 120) return { ok: false, error: "external_id_too_long" };

  const ordered_at = parseDate(val("ordered_at"), opts.dayFirst ?? true);
  if (!ordered_at) return { ok: false, error: "invalid_ordered_at" };

  const sourceStatus = val("status");
  const mapped = mapStatus(sourceStatus, opts.mappings);
  const explicitPayment = mapPayment(val("payment_status"));
  // Sans information de paiement, une commande livrée est considérée payée
  // (paiement à la livraison, carte…) ; ajustable par les correspondances de statut.
  const payment_status: PaymentStatus =
    explicitPayment ?? mapped.payment ?? (mapped.status === "delivered" ? "paid" : "unpaid");

  const quantity = parseAmount(val("quantity"));
  const unitPrice = parseAmount(val("unit_price"));
  const total = parseAmount(val("total_amount")) ?? (unitPrice != null ? unitPrice * (quantity ?? 1) : null);
  if (total != null && total < 0) return { ok: false, error: "negative_amount" };

  const sku = val("product_sku");
  const productName = val("product_name");
  const customerName = val("customer_name");
  const phone = val("customer_phone");
  const city = val("customer_city");
  const currency = val("currency");

  return {
    ok: true,
    order: {
      external_id,
      ordered_at,
      status: mapped.status,
      payment_status,
      contact_attempt: mapped.contactAttempt,
      source_status: sourceStatus,
      total_amount: total,
      currency: currency && /^[A-Za-z]{3}$/.test(currency) ? currency.toUpperCase() : null,
      market: val("market"),
      channel: val("channel"),
      customer: customerName || phone ? { name: customerName, phone, city } : null,
      item:
        sku || productName
          ? { sku, name: productName, quantity: quantity && quantity > 0 ? quantity : 1, unit_price: unitPrice }
          : null,
      shipping_fee: parseAmount(val("shipping_fee")) ?? 0,
      delivered_at: parseDate(val("delivered_at"), opts.dayFirst ?? true),
    },
  };
}

export function normalizeCsvRow(row: string[], mapping: ColumnMapping, opts: NormalizeOptions = {}): NormalizeResult {
  return normalizeRecord((f) => {
    const idx = mapping[f];
    return idx == null ? null : (row[idx] ?? null);
  }, opts);
}

/** Webhook : accepte les noms de champs du modèle (external_id, status…) ou leurs synonymes. */
export function normalizeObject(obj: Record<string, unknown>, opts: NormalizeOptions = {}): NormalizeResult {
  const keys = Object.keys(obj);
  const mapping = guessMapping(keys);
  for (const f of ORDER_FIELDS) if (f in obj) mapping[f] = keys.indexOf(f);
  const values = keys.map((k) => (obj[k] == null ? "" : String(obj[k])));
  return normalizeCsvRow(values, mapping, opts);
}
