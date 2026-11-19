import { describe, expect, it } from "vitest";
import { parseCsv } from "./csv";
import { guessMapping, mapStatus, normalizeCsvRow, normalizeObject, parseAmount, parseDate } from "./normalize";

describe("parseCsv", () => {
  it("detects the delimiter and handles quotes, escaped quotes, multiline fields and BOM", () => {
    const csv = '﻿id;client;note\r\n1;"Diop; Awa";"Il a dit ""ok"""\r\n2;Ba;"ligne 1\nligne 2"\r\n\r\n';
    const { headers, rows, delimiter } = parseCsv(csv);
    expect(delimiter).toBe(";");
    expect(headers).toEqual(["id", "client", "note"]);
    expect(rows).toEqual([
      ["1", "Diop; Awa", 'Il a dit "ok"'],
      ["2", "Ba", "ligne 1\nligne 2"],
    ]);
  });

  it("parses comma-separated files without trailing newline", () => {
    expect(parseCsv("a,b\n1,2").rows).toEqual([["1", "2"]]);
  });
});

describe("guessMapping", () => {
  it("maps French and English headers", () => {
    const m = guessMapping(["N° commande", "Date de commande", "Statut", "Montant total", "Pays", "Nom client", "Téléphone", "Produit", "Quantité"]);
    expect(m).toMatchObject({
      external_id: 0, ordered_at: 1, status: 2, total_amount: 3, market: 4, customer_name: 5, customer_phone: 6, product_name: 7, quantity: 8,
    });
    const en = guessMapping(["Order ID", "Created At", "Order Status", "Total", "Currency", "Country", "SKU", "Qty", "Unit Price"]);
    expect(en).toMatchObject({ external_id: 0, ordered_at: 1, status: 2, total_amount: 3, currency: 4, market: 5, product_sku: 6, quantity: 7, unit_price: 8 });
  });
});

describe("parseAmount", () => {
  it.each([
    ["1 234,50 €", 1234.5],
    ["1,234.50", 1234.5],
    ["12 500 FCFA", 12500],
    ["12,5", 12.5],
    ["1,234", 1234],
    ["1.234.567", 1234567],
    ["$99", 99],
    ["", null],
    ["abc", null],
  ])("%s → %s", (raw, expected) => {
    expect(parseAmount(raw)).toBe(expected);
  });
});

describe("parseDate", () => {
  it("parses ISO dates and datetimes", () => {
    expect(parseDate("2026-03-05")).toBe("2026-03-05T12:00:00.000Z");
    expect(parseDate("2026-03-05 14:30")).toBe("2026-03-05T14:30:00.000Z");
    expect(parseDate("2026-03-05T14:30:00+01:00")).toBe("2026-03-05T13:30:00.000Z");
  });

  it("parses day-first dates and resolves ambiguity", () => {
    expect(parseDate("05/03/2026")).toBe("2026-03-05T12:00:00.000Z");
    expect(parseDate("05/03/2026", false)).toBe("2026-05-03T12:00:00.000Z");
    expect(parseDate("03/25/2026")).toBe("2026-03-25T12:00:00.000Z");
    expect(parseDate("31.12.25 08:15")).toBe("2025-12-31T08:15:00.000Z");
  });

  it("rejects invalid dates", () => {
    expect(parseDate("31/02/2026")).toBeNull();
    expect(parseDate("not a date")).toBeNull();
  });
});

describe("mapStatus", () => {
  it.each([
    ["Livrée", "delivered"],
    ["En cours de livraison", "shipped"],
    ["Delivered", "delivered"],
    ["Retournée", "returned"],
    ["Refusé par le client", "returned"],
    ["Annulée", "cancelled"],
    ["Confirmée", "confirmed"],
    ["Nouvelle", "pending"],
    ["", "pending"],
  ])("%s → %s", (raw, expected) => {
    expect(mapStatus(raw).status).toBe(expected);
  });

  it("flags unreachable customers as contact attempts", () => {
    expect(mapStatus("Injoignable")).toEqual({ status: "pending", payment: null, contactAttempt: true });
  });

  it("gives priority to configured mappings (case and accent insensitive)", () => {
    const r = mapStatus("LIVRÉE", [
      { source_status: "livree", order_status: "delivered", payment_status: "unpaid", counts_as_contact_attempt: false },
    ]);
    expect(r).toEqual({ status: "delivered", payment: "unpaid", contactAttempt: false });
  });
});

describe("normalize rows", () => {
  const headers = ["Order ID", "Date", "Status", "Total", "Country", "Customer", "SKU", "Qty", "Unit price"];
  const mapping = guessMapping(headers);

  it("normalizes a CSV row and infers payment for delivered orders", () => {
    const r = normalizeCsvRow(["A-1", "2026-11-02 10:00", "Livrée", "", "SN", "Awa Diop", "SER-01", "2", "12 500"], mapping);
    expect(r.ok).toBe(true);
    if (!r.ok) return;
    expect(r.order).toMatchObject({
      external_id: "A-1",
      status: "delivered",
      payment_status: "paid",
      total_amount: 25000,
      market: "SN",
      customer: { name: "Awa Diop", phone: null, city: null },
      item: { sku: "SER-01", quantity: 2, unit_price: 12500 },
    });
  });

  it("reports rows without id or valid date", () => {
    expect(normalizeCsvRow(["", "2026-11-02", "", "10"], mapping)).toEqual({ ok: false, error: "missing_external_id" });
    expect(normalizeCsvRow(["A-2", "hier", "", "10"], mapping)).toEqual({ ok: false, error: "invalid_ordered_at" });
  });

  it("normalizes webhook objects using model field names or synonyms", () => {
    const r = normalizeObject({ external_id: "W-9", ordered_at: "2026-11-02T08:00:00Z", status: "shipped", total_amount: 49.9, currency: "eur" });
    expect(r.ok && r.order).toMatchObject({ external_id: "W-9", status: "shipped", total_amount: 49.9, currency: "EUR", payment_status: "unpaid" });
    const r2 = normalizeObject({ order_number: "W-10", created_at: "2026-11-02", statut: "Annulée", montant: "15,00" });
    expect(r2.ok && r2.order).toMatchObject({ external_id: "W-10", status: "cancelled", total_amount: 15 });
  });
});
