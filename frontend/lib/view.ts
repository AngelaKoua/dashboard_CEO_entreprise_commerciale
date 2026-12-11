import "server-only";
import type { DeltaInfo } from "@/components/ui";
import type { PageContext } from "./context";
import { interpolate } from "./i18n";
import { bucketFor, bucketSeries, computeKpis, dailySeries, filterRows, groupTotals, sumRows, type Dimension, type Kpis, type MetricRow } from "@ceo/backend/core/kpi/metrics";
import type { PageFilters } from "@ceo/backend/server/data";

/** Variation relative (montants, volumes) ou en points (taux). */
export function makeDelta(
  ctx: PageContext,
  current: number | null,
  previous: number | null,
  opts: { mode?: "relative" | "points"; goodWhen?: "up" | "down" } = {},
): DeltaInfo | null {
  const { mode = "relative", goodWhen = "up" } = opts;
  if (current == null || previous == null) return null;
  let change: number;
  let text: string;
  if (mode === "points") {
    change = current - previous;
    const pts = change * 100;
    text = `${pts >= 0 ? "+" : ""}${ctx.fmt.number(pts, 1)} pt${Math.abs(pts) >= 2 ? "s" : ""}`;
  } else {
    if (previous === 0) return null;
    change = (current - previous) / Math.abs(previous);
    text = `${change >= 0 ? "+" : ""}${ctx.fmt.pct(change, 1)}`;
  }
  const threshold = mode === "points" ? 0.001 : 0.005;
  const direction = Math.abs(change) < threshold ? "flat" : change > 0 ? "up" : "down";
  const tone = direction === "flat" ? "neutral" : (direction === "up") === (goodWhen === "up") ? "good" : "bad";
  return { text, direction, tone };
}

/** Prépare les KPI de la période et de la période précédente. */
export function periodKpis(rows: MetricRow[], f: PageFilters) {
  const scoped = { marketId: f.marketId };
  const current = filterRows(rows, { ...scoped, from: f.period.from, to: f.period.to });
  const previous = filterRows(rows, { ...scoped, from: f.period.prevFrom, to: f.period.prevTo });
  return { rows: current, kpis: computeKpis(sumRows(current)), prev: computeKpis(sumRows(previous)) };
}

/** Série temporelle prête pour un graphique (agrégée par semaine/mois sur les longues périodes). */
export function chartSeries(rows: MetricRow[], f: PageFilters) {
  const bucket = bucketFor(f.period.days);
  return { bucket, points: bucketSeries(dailySeries(rows, f.period.from, f.period.to), bucket) };
}

/** Ventilation par dimension, triée par chiffre d'affaires puis volume. */
export function breakdown(rows: MetricRow[], dim: Dimension, names: Map<string, { name: string }>, unknown: string) {
  return [...groupTotals(rows, dim).entries()]
    .map(([id, t]) => ({ id, name: id ? (names.get(id)?.name ?? unknown) : unknown, kpis: computeKpis(t) as Kpis }))
    .filter((r) => r.kpis.created > 0 || r.kpis.revenue > 0 || r.kpis.spend > 0)
    .sort((a, b) => b.kpis.revenue - a.kpis.revenue || b.kpis.created - a.kpis.created);
}

export function periodCaption(ctx: PageContext, f: PageFilters, marketName?: string | null) {
  const range = interpolate(ctx.dict.period.range, { from: ctx.fmt.date(f.period.from), to: ctx.fmt.date(f.period.to) });
  return [ctx.org.name, marketName, range].filter(Boolean).join(" · ");
}
