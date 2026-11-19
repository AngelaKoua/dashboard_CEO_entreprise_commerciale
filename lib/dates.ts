// Manipulation de dates « jour » au format ISO YYYY-MM-DD, sans dépendance au fuseau du serveur.

export const PERIOD_KEYS = ["7d", "30d", "90d", "12m", "mtd", "ytd"] as const;
export type PeriodKey = (typeof PERIOD_KEYS)[number];

export interface Period {
  key: PeriodKey;
  from: string;
  to: string;
  /** Période précédente de même durée, juste avant `from` */
  prevFrom: string;
  prevTo: string;
  days: number;
}

const ISO = /^\d{4}-\d{2}-\d{2}$/;

export function isIsoDate(value: unknown): value is string {
  return typeof value === "string" && ISO.test(value) && !Number.isNaN(Date.parse(`${value}T00:00:00Z`));
}

export function addDays(day: string, n: number): string {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/** Nombre de jours inclusifs entre deux dates. */
export function daysBetween(from: string, to: string): number {
  return Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000) + 1;
}

/** Date du jour dans le fuseau de l'organisation. */
export function todayInTimeZone(timeZone: string, now: Date = new Date()): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).format(now);
}

export function isPeriodKey(value: unknown): value is PeriodKey {
  return typeof value === "string" && (PERIOD_KEYS as readonly string[]).includes(value);
}

export function resolvePeriod(key: PeriodKey, today: string): Period {
  let from: string;
  switch (key) {
    case "7d":
      from = addDays(today, -6);
      break;
    case "90d":
      from = addDays(today, -89);
      break;
    case "12m":
      from = addDays(today, -364);
      break;
    case "mtd":
      from = `${today.slice(0, 7)}-01`;
      break;
    case "ytd":
      from = `${today.slice(0, 4)}-01-01`;
      break;
    default:
      from = addDays(today, -29);
  }
  const days = daysBetween(from, today);
  return { key, from, to: today, prevTo: addDays(from, -1), prevFrom: addDays(from, -days), days };
}

/** Liste de tous les jours entre deux dates (inclus). */
export function eachDay(from: string, to: string): string[] {
  const out: string[] = [];
  for (let d = from; d <= to; d = addDays(d, 1)) out.push(d);
  return out;
}
