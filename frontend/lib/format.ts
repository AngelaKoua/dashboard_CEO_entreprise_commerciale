import type { Locale } from "./i18n";

const intlLocale = (locale: Locale) => (locale === "fr" ? "fr-FR" : "en-US");

export type FormatKind = "money" | "moneyCompact" | "number" | "compact" | "pct" | "ratio" | "days";

export interface Formatter {
  money: (v: number | null | undefined) => string;
  moneyCompact: (v: number | null | undefined) => string;
  number: (v: number | null | undefined, digits?: number) => string;
  compact: (v: number | null | undefined) => string;
  /** v est une fraction (0.42 → 42 %) */
  pct: (v: number | null | undefined, digits?: number) => string;
  /** multiplicateur (ROAS 3.2 → 3,2×) */
  ratio: (v: number | null | undefined) => string;
  date: (iso: string | Date | null | undefined) => string;
  dateTime: (iso: string | Date | null | undefined) => string;
  shortDate: (iso: string) => string;
  format: (kind: FormatKind, v: number | null | undefined) => string;
}

const DASH = "—";

/** Les dates « jour » (YYYY-MM-DD) sont interprétées à midi UTC pour éviter tout décalage de fuseau. */
function toDate(value: string | Date): Date {
  if (value instanceof Date) return value;
  return /^\d{4}-\d{2}-\d{2}$/.test(value) ? new Date(`${value}T12:00:00Z`) : new Date(value);
}

export function createFormatter(locale: Locale, currency: string, timeZone = "UTC"): Formatter {
  const l = intlLocale(locale);
  const money = new Intl.NumberFormat(l, { style: "currency", currency, maximumFractionDigits: 0 });
  const moneyCompact = new Intl.NumberFormat(l, {
    style: "currency",
    currency,
    notation: "compact",
    maximumFractionDigits: 1,
  });
  const compact = new Intl.NumberFormat(l, { notation: "compact", maximumFractionDigits: 1 });
  const dayFmt = new Intl.DateTimeFormat(l, { day: "2-digit", month: "short", year: "numeric", timeZone: "UTC" });
  const shortFmt = new Intl.DateTimeFormat(l, { day: "2-digit", month: "short", timeZone: "UTC" });
  const dateTimeFmt = new Intl.DateTimeFormat(l, {
    day: "2-digit",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
    timeZone,
  });

  const ok = (v: number | null | undefined): v is number => typeof v === "number" && Number.isFinite(v);

  const f: Formatter = {
    money: (v) => (ok(v) ? money.format(v) : DASH),
    moneyCompact: (v) => (ok(v) ? (Math.abs(v) < 10000 ? money.format(v) : moneyCompact.format(v)) : DASH),
    number: (v, digits = 0) =>
      ok(v) ? new Intl.NumberFormat(l, { maximumFractionDigits: digits, minimumFractionDigits: digits }).format(v) : DASH,
    compact: (v) => (ok(v) ? (Math.abs(v) < 10000 ? f.number(v) : compact.format(v)) : DASH),
    pct: (v, digits = 1) =>
      ok(v)
        ? new Intl.NumberFormat(l, { style: "percent", maximumFractionDigits: digits, minimumFractionDigits: digits }).format(v)
        : DASH,
    ratio: (v) => (ok(v) ? `${f.number(v, 2)}×` : DASH),
    date: (iso) => (iso ? dayFmt.format(toDate(iso)) : DASH),
    dateTime: (iso) => (iso ? dateTimeFmt.format(toDate(iso)) : DASH),
    shortDate: (iso) => shortFmt.format(toDate(iso)),
    format: (kind, v) => {
      switch (kind) {
        case "money":
          return f.money(v);
        case "moneyCompact":
          return f.moneyCompact(v);
        case "compact":
          return f.compact(v);
        case "pct":
          return f.pct(v);
        case "ratio":
          return f.ratio(v);
        case "days":
          return ok(v) ? `${f.number(v, 1)} ${locale === "fr" ? "j" : "d"}` : DASH;
        default:
          return f.number(v);
      }
    },
  };
  return f;
}
