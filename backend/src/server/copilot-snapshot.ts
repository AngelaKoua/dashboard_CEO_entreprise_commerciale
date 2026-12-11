import "server-only";
import type { AppContext } from "./context";
import {
  loadAlertRows,
  loadAlertRules,
  loadAlertSnapshot,
  loadCashBalances,
  loadDimensions,
  loadInventory,
  loadPeriodMetrics,
  loadReceivablesAging,
  loadTargets,
} from "./data";
import { resolvePeriod } from "../core/dates";
import { evaluateRules, maxWindow } from "../core/kpi/alerts";
import { analyzeBottlenecks } from "../core/kpi/bottlenecks";
import { computeKpis, filterRows, groupTotals, sumRows, type Kpis } from "../core/kpi/metrics";

const pct = (v: number | null) => (v == null ? null : Math.round(v * 1000) / 10);
const money = (v: number | null) => (v == null ? null : Math.round(v));
const num = (v: number | null, d = 1) => (v == null ? null : Math.round(v * 10 ** d) / 10 ** d);

/** Indicateurs exposés au LLM ; les coûts et marges seulement si le rôle y a droit. */
function pick(k: Kpis, days: number, fin: boolean) {
  const base = {
    orders: k.created,
    confirmationRate: pct(k.confirmationRate),
    cancellationRate: pct(k.cancellationRate),
    deliveries: k.deliveries,
    deliveriesPerDay: num(k.deliveries / days),
    deliveryRate: pct(k.deliveryRate),
    returnRate: pct(k.returnRate),
    revenue: money(k.revenue),
    averageOrderValue: money(k.aov),
    adSpend: money(k.spend),
    costPerDelivery: money(k.cpa),
    roas: num(k.roas, 2),
  };
  if (!fin) return base;
  return {
    ...base,
    costOfGoods: money(k.cogs),
    logisticsCost: money(k.logistics),
    returnCost: money(k.returnCost),
    commissions: money(k.commission),
    contributionMargin: money(k.contribution),
    contributionMarginRate: pct(k.contributionPct),
  };
}

/**
 * Résumé déterministe de la situation (30 derniers jours) transmis au Copilot.
 * Tous les chiffres viennent du moteur de KPI — le LLM ne calcule rien.
 */
export async function buildCopilotSnapshot(ctx: AppContext) {
  const period = resolvePeriod("30d", ctx.today);
  const fin = ctx.canSeeFinancials;
  const [rows, dims, targets, rules, alertSnapshot, inventory] = await Promise.all([
    loadPeriodMetrics(ctx, period),
    loadDimensions(ctx),
    loadTargets(ctx),
    loadAlertRules(ctx),
    loadAlertSnapshot(ctx),
    loadInventory(ctx),
  ]);
  const alertRows = await loadAlertRows(ctx, maxWindow(rules));

  const current = filterRows(rows, { from: period.from, to: period.to });
  const previous = filterRows(rows, { from: period.prevFrom, to: period.prevTo });
  const kpis = computeKpis(sumRows(current));
  const prev = computeKpis(sumRows(previous));
  const byMarket = groupTotals(current, "marketId");

  const breakdown = (dim: "marketId" | "channelId", names: Map<string, { name: string }>) =>
    [...groupTotals(current, dim).entries()]
      .map(([id, t]) => ({ name: id ? (names.get(id)?.name ?? "?") : "?", k: computeKpis(t) }))
      .filter((r) => r.k.created > 0 || r.k.revenue > 0)
      .sort((a, b) => b.k.revenue - a.k.revenue)
      .slice(0, 8)
      .map((r) => ({ name: r.name, ...pick(r.k, period.days, fin) }));

  const bottlenecks = analyzeBottlenecks({ kpis, days: period.days, targets, byMarket, includeFinancials: fin }).map((b) => ({
    kind: b.kind,
    market: b.marketId ? (dims.marketById.get(b.marketId)?.name ?? null) : null,
    extraDeliveriesPerDayIfFixed: num(b.impactPerDay),
    current: b.kind === "unprofitable" ? money(b.current) : b.kind === "volume" ? num(b.current) : pct(b.current),
    target: b.kind === "volume" ? b.target : b.kind === "unprofitable" ? 0 : pct(b.target),
    extraOrdersPerDayNeeded: b.extraOrdersPerDay != null ? Math.round(b.extraOrdersPerDay) : undefined,
  }));

  const alerts = evaluateRules(rules, alertRows, ctx.today, alertSnapshot)
    .filter((a) => a.triggered)
    .map((a) => ({ name: a.rule.name, metric: a.rule.metric, value: num(a.value), threshold: Number(a.rule.threshold), severity: a.rule.severity }));

  const reorder = inventory
    .filter((i) => i.needs_reorder || i.is_out_of_stock)
    .sort((a, b) => (a.coverage_days ?? 0) - (b.coverage_days ?? 0))
    .slice(0, 8)
    .map((i) => ({
      product: dims.productById.get(i.product_id)?.name ?? "?",
      warehouse: dims.warehouseById.get(i.warehouse_id)?.name ?? "?",
      onHand: i.on_hand,
      coverageDays: i.coverage_days,
      incoming: i.incoming_qty,
      outOfStock: i.is_out_of_stock,
    }));

  let cash: Record<string, number | null> | undefined;
  if (fin) {
    const [balances, aging] = await Promise.all([loadCashBalances(ctx), loadReceivablesAging(ctx)]);
    cash = {
      available: money(balances.filter((b) => b.type !== "carrier_wallet").reduce((s, b) => s + (b.balance_base ?? 0), 0)),
      heldByCarriers: money(balances.filter((b) => b.type === "carrier_wallet").reduce((s, b) => s + (b.balance_base ?? 0), 0)),
      receivablesTotal: money(aging.reduce((s, a) => s + a.amount_base, 0)),
      receivablesOverdue: money(aging.filter((a) => a.bucket !== "not_due").reduce((s, a) => s + a.amount_base, 0)),
    };
  }

  return {
    company: { name: ctx.org.name, industry: ctx.org.industry, currency: ctx.org.base_currency, today: ctx.today },
    period: { from: period.from, to: period.to, days: period.days, comparedTo: { from: period.prevFrom, to: period.prevTo } },
    definitions: {
      deliveryRate: "deliveries / (deliveries + returns) recorded in the period, %",
      confirmationRate: "confirmed / orders placed in the period, %",
      contributionMargin: "revenue − cost of goods − logistics − returns − commissions − ad spend",
    },
    targets: {
      deliveriesPerDay: targets.ordersDeliveredPerDay,
      deliveryRate: pct(targets.deliveryRate),
      confirmationRate: pct(targets.confirmationRate),
      ...(fin ? { contributionMarginPerMonth: targets.contributionPerMonth } : {}),
    },
    current: pick(kpis, period.days, fin),
    previous: pick(prev, period.days, fin),
    bottlenecks,
    byMarket: breakdown("marketId", dims.marketById),
    byChannel: breakdown("channelId", dims.channelById),
    triggeredAlerts: alerts,
    inventoryAtRisk: reorder,
    ...(cash ? { cash } : {}),
  };
}
