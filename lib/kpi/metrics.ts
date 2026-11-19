// =============================================================================
// Moteur de KPI — fonctions pures, sans accès base de données.
// Entrée : lignes quotidiennes marché × canal renvoyées par la RPC get_daily_metrics.
// Sortie : totaux, indicateurs dérivés, séries temporelles, ventilations.
// =============================================================================

import { eachDay } from "../dates";

export interface Totals {
  created: number;
  confirmed: number;
  shipped: number;
  delivered: number;
  returned: number;
  cancelled: number;
  /** Livraisons réalisées dans la période (date de livraison) */
  deliveries: number;
  /** Retours réceptionnés dans la période (date de retour) */
  returns: number;
  revenue: number;
  cogs: number;
  logistics: number;
  returnCost: number;
  commission: number;
  spend: number;
  impressions: number;
  clicks: number;
  leads: number;
}

export interface MetricRow extends Totals {
  day: string;
  marketId: string | null;
  channelId: string | null;
}

export const TOTAL_KEYS: (keyof Totals)[] = [
  "created", "confirmed", "shipped", "delivered", "returned", "cancelled", "deliveries", "returns",
  "revenue", "cogs", "logistics", "returnCost", "commission", "spend", "impressions", "clicks", "leads",
];

export const FINANCIAL_KEYS: (keyof Totals)[] = ["cogs", "logistics", "returnCost", "commission"];

export function emptyTotals(): Totals {
  return {
    created: 0, confirmed: 0, shipped: 0, delivered: 0, returned: 0, cancelled: 0, deliveries: 0, returns: 0,
    revenue: 0, cogs: 0, logistics: 0, returnCost: 0, commission: 0, spend: 0, impressions: 0, clicks: 0, leads: 0,
  };
}

/** Décode le format compact (tableau de tableaux) de la RPC. */
export function decodeMetricRows(raw: unknown): MetricRow[] {
  if (!Array.isArray(raw)) return [];
  return raw.map((r: unknown[]) => {
    const n = (i: number) => Number(r[i] ?? 0) || 0;
    return {
      day: String(r[0]),
      marketId: (r[1] as string | null) ?? null,
      channelId: (r[2] as string | null) ?? null,
      created: n(3), confirmed: n(4), shipped: n(5), delivered: n(6), returned: n(7), cancelled: n(8),
      deliveries: n(9), revenue: n(10), cogs: n(11), logistics: n(12), returnCost: n(13), commission: n(14),
      spend: n(15), impressions: n(16), clicks: n(17), leads: n(18), returns: n(19),
    };
  });
}

/** Masque les coûts pour les rôles qui n'ont pas accès aux données financières. */
export function maskFinancials(rows: MetricRow[]): MetricRow[] {
  return rows.map((r) => ({ ...r, cogs: 0, logistics: 0, returnCost: 0, commission: 0 }));
}

export function sumRows(rows: Iterable<Totals>): Totals {
  const t = emptyTotals();
  for (const r of rows) for (const k of TOTAL_KEYS) t[k] += r[k];
  return t;
}

export interface RowFilter {
  from?: string;
  to?: string;
  marketId?: string | null;
  channelId?: string | null;
}

export function filterRows(rows: MetricRow[], f: RowFilter): MetricRow[] {
  return rows.filter(
    (r) =>
      (!f.from || r.day >= f.from) &&
      (!f.to || r.day <= f.to) &&
      (!f.marketId || r.marketId === f.marketId) &&
      (!f.channelId || r.channelId === f.channelId),
  );
}

const div = (a: number, b: number): number | null => (b > 0 ? a / b : null);

export interface Kpis extends Totals {
  /** CA − COGS − logistique − retours − commissions − publicité */
  contribution: number;
  contributionPct: number | null;
  grossMargin: number;
  grossMarginPct: number | null;
  confirmationRate: number | null;
  cancellationRate: number | null;
  /**
   * Livraisons / (livraisons + retours) enregistrées dans la période.
   * Mesuré sur les événements et non par cohorte : une cohorte récente compte
   * déjà ses livraisons mais pas encore ses retours, ce qui gonflerait le taux.
   */
  deliveryRate: number | null;
  returnRate: number | null;
  /** Livrées / commandes créées (cohorte) */
  endToEndRate: number | null;
  aov: number | null;
  /** Dépense pub / livraisons */
  cpa: number | null;
  /** Dépense pub / commandes créées */
  costPerOrder: number | null;
  cpl: number | null;
  roas: number | null;
  ctr: number | null;
}

export function computeKpis(t: Totals): Kpis {
  const contribution = t.revenue - t.cogs - t.logistics - t.returnCost - t.commission - t.spend;
  const grossMargin = t.revenue - t.cogs;
  const resolved = t.deliveries + t.returns;
  return {
    ...t,
    contribution,
    contributionPct: div(contribution, t.revenue),
    grossMargin,
    grossMarginPct: div(grossMargin, t.revenue),
    confirmationRate: div(t.confirmed, t.created),
    cancellationRate: div(t.cancelled, t.created),
    deliveryRate: div(t.deliveries, resolved),
    returnRate: div(t.returns, resolved),
    endToEndRate: div(t.delivered, t.created),
    aov: div(t.revenue, t.deliveries),
    cpa: t.spend > 0 ? div(t.spend, t.deliveries) : null,
    costPerOrder: t.spend > 0 ? div(t.spend, t.created) : null,
    cpl: t.spend > 0 ? div(t.spend, t.leads) : null,
    roas: div(t.revenue, t.spend),
    ctr: div(t.clicks, t.impressions),
  };
}

/** Variation relative (0.12 = +12 %). Null si la base est nulle. */
export function relativeChange(current: number | null, previous: number | null): number | null {
  if (current == null || previous == null || previous === 0) return null;
  return (current - previous) / Math.abs(previous);
}

/** Écart absolu pour des taux (en points : 0.03 = +3 pts). */
export function pointChange(current: number | null, previous: number | null): number | null {
  if (current == null || previous == null) return null;
  return current - previous;
}

export type Dimension = "marketId" | "channelId";

/** Ventile les lignes par marché ou par canal. Clé "" = non renseigné. */
export function groupTotals(rows: MetricRow[], dim: Dimension): Map<string, Totals> {
  const out = new Map<string, Totals>();
  for (const r of rows) {
    const key = r[dim] ?? "";
    const t = out.get(key) ?? emptyTotals();
    for (const k of TOTAL_KEYS) t[k] += r[k];
    out.set(key, t);
  }
  return out;
}

export interface DailyPoint extends Kpis {
  day: string;
}

/** Série quotidienne continue (les jours sans activité sont à zéro). */
export function dailySeries(rows: MetricRow[], from: string, to: string): DailyPoint[] {
  const byDay = new Map<string, Totals>();
  for (const r of rows) {
    if (r.day < from || r.day > to) continue;
    const t = byDay.get(r.day) ?? emptyTotals();
    for (const k of TOTAL_KEYS) t[k] += r[k];
    byDay.set(r.day, t);
  }
  return eachDay(from, to).map((day) => ({ day, ...computeKpis(byDay.get(day) ?? emptyTotals()) }));
}

/**
 * Moyenne glissante d'un ratio : recalculé sur la somme des numérateurs et
 * dénominateurs de la fenêtre (et non moyenne de ratios quotidiens bruités).
 */
export function rollingRatio(
  series: Totals[],
  numerator: (t: Totals) => number,
  denominator: (t: Totals) => number,
  window = 7,
): (number | null)[] {
  return series.map((_, i) => {
    let num = 0;
    let den = 0;
    for (let j = Math.max(0, i - window + 1); j <= i; j++) {
      num += numerator(series[j]);
      den += denominator(series[j]);
    }
    return den > 0 ? num / den : null;
  });
}

/** Regroupe une série quotidienne par semaine ou par mois quand la période est longue. */
export function bucketSeries(points: DailyPoint[], bucket: "day" | "week" | "month"): DailyPoint[] {
  if (bucket === "day") return points;
  const keyOf = (day: string) => {
    if (bucket === "month") return `${day.slice(0, 7)}-01`;
    const d = new Date(`${day}T00:00:00Z`);
    const dow = (d.getUTCDay() + 6) % 7; // lundi = 0
    d.setUTCDate(d.getUTCDate() - dow);
    return d.toISOString().slice(0, 10);
  };
  const groups = new Map<string, Totals>();
  for (const p of points) {
    const k = keyOf(p.day);
    const t = groups.get(k) ?? emptyTotals();
    for (const key of TOTAL_KEYS) t[key] += p[key];
    groups.set(k, t);
  }
  return [...groups.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([day, t]) => ({ day, ...computeKpis(t) }));
}

export function bucketFor(days: number): "day" | "week" | "month" {
  if (days > 180) return "month";
  if (days > 60) return "week";
  return "day";
}
