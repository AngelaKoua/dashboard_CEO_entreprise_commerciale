import "server-only";
import { cache } from "react";
import type { AppContext } from "./context";
import { addDays, isPeriodKey, resolvePeriod, type Period } from "../core/dates";
import type { AlertRule } from "../core/kpi/alerts";
import { decodeMetricRows, maskFinancials, type MetricRow } from "../core/kpi/metrics";
import { resolveTargets, type TargetRow } from "../core/kpi/targets";

// -----------------------------------------------------------------------------
// Paramètres d'URL communs aux pages : ?period=30d&market=<uuid>
// -----------------------------------------------------------------------------
export type SearchParams = Promise<Record<string, string | string[] | undefined>>;

export interface PageFilters {
  period: Period;
  marketId: string | null;
}

export async function readFilters(ctx: AppContext, searchParams: SearchParams): Promise<PageFilters> {
  const sp = await searchParams;
  const key = typeof sp.period === "string" && isPeriodKey(sp.period) ? sp.period : "30d";
  const market = typeof sp.market === "string" && /^[0-9a-f-]{36}$/i.test(sp.market) ? sp.market : null;
  return { period: resolvePeriod(key, ctx.today), marketId: market };
}

function check<T>(res: { data: T | null; error: { message: string } | null }): T {
  if (res.error) throw new Error(res.error.message);
  return res.data as T;
}

// -----------------------------------------------------------------------------
// Référentiels
// -----------------------------------------------------------------------------
export interface Market {
  id: string;
  code: string;
  name: string;
  country_code: string | null;
  currency_code: string;
  default_delivery_cost: number | null;
}
export interface Named {
  id: string;
  name: string;
}

export const loadDimensions = cache(async (ctx: AppContext) => {
  const org = ctx.org.id;
  const [markets, channels, carriers, products, warehouses] = await Promise.all([
    ctx.supabase.from("markets").select("id, code, name, country_code, currency_code, default_delivery_cost").eq("organization_id", org).order("name"),
    ctx.supabase.from("channels").select("id, name, type").eq("organization_id", org).order("name"),
    ctx.supabase.from("carriers").select("id, name, kind, collects_cash").eq("organization_id", org).order("name"),
    ctx.supabase.from("products").select("id, sku, name, category").eq("organization_id", org).order("name"),
    ctx.supabase.from("warehouses").select("id, name, market_id").eq("organization_id", org).order("name"),
  ]);
  const toMap = <T extends { id: string }>(rows: T[]) => new Map(rows.map((r) => [r.id, r]));
  return {
    markets: check(markets) as Market[],
    marketById: toMap(check(markets) as Market[]),
    channelById: toMap(check(channels) as (Named & { type: string })[]),
    carrierById: toMap(check(carriers) as (Named & { kind: string; collects_cash: boolean })[]),
    productById: toMap(check(products) as (Named & { sku: string; category: string | null })[]),
    warehouseById: toMap(check(warehouses) as (Named & { market_id: string | null })[]),
  };
});

// -----------------------------------------------------------------------------
// Métriques quotidiennes (période courante + précédente, en un seul appel)
// -----------------------------------------------------------------------------
export const loadMetrics = cache(async (ctx: AppContext, from: string, to: string): Promise<MetricRow[]> => {
  const raw = check(await ctx.supabase.rpc("get_daily_metrics", { p_org: ctx.org.id, p_from: from, p_to: to }));
  const rows = decodeMetricRows(raw);
  return ctx.canSeeFinancials ? rows : maskFinancials(rows);
});

export async function loadPeriodMetrics(ctx: AppContext, period: Period) {
  return loadMetrics(ctx, period.prevFrom, period.to);
}

export const loadTargets = cache(async (ctx: AppContext, marketId: string | null = null) => {
  const rows = check(
    await ctx.supabase
      .from("kpi_targets")
      .select("metric, market_id, period, target_value, valid_from, valid_to")
      .eq("organization_id", ctx.org.id),
  ) as TargetRow[];
  return resolveTargets(rows, ctx.today, marketId);
});

export const loadAlertRules = cache(async (ctx: AppContext) => {
  return check(
    await ctx.supabase
      .from("alert_rules")
      .select("id, name, metric, market_id, operator, threshold, window_days, severity, is_enabled")
      .eq("organization_id", ctx.org.id)
      .order("severity"),
  ) as AlertRule[];
});

// -----------------------------------------------------------------------------
// Ventes
// -----------------------------------------------------------------------------
export interface OrderListItem {
  id: string;
  order_number: string;
  ordered_at: string;
  status: string;
  payment_status: string;
  total_amount: number;
  currency_code: string;
  market_id: string | null;
  channel_id: string | null;
  customer: { name: string } | null;
}

export async function loadRecentOrders(ctx: AppContext, f: PageFilters, page: number, pageSize = 15) {
  let q = ctx.supabase
    .from("orders")
    .select("id, order_number, ordered_at, status, payment_status, total_amount, currency_code, market_id, channel_id, customer:customers(name)", {
      count: "estimated",
    })
    .eq("organization_id", ctx.org.id)
    .order("ordered_at", { ascending: false })
    .range(page * pageSize, page * pageSize + pageSize - 1);
  if (f.marketId) q = q.eq("market_id", f.marketId);
  const res = await q;
  if (res.error) throw new Error(res.error.message);
  return { rows: (res.data ?? []) as unknown as OrderListItem[], total: res.count ?? 0 };
}

// -----------------------------------------------------------------------------
// Logistique, produits
// -----------------------------------------------------------------------------
export interface CarrierMetrics {
  carrier_id: string;
  shipped: number;
  delivered: number;
  returned: number;
  in_transit: number;
  avg_hours_to_deliver: number | null;
  logistics_cost_base: number;
  return_cost_base: number;
}

export async function loadCarrierMetrics(ctx: AppContext, period: Period, marketId: string | null = null) {
  const rows = check(
    await ctx.supabase.rpc("get_carrier_metrics", { p_org: ctx.org.id, p_from: period.from, p_to: period.to, p_market: marketId }),
  ) as CarrierMetrics[];
  return rows.map((r) => ({
    ...r,
    avg_hours_to_deliver: r.avg_hours_to_deliver == null ? null : Number(r.avg_hours_to_deliver),
    logistics_cost_base: ctx.canSeeFinancials ? Number(r.logistics_cost_base) : 0,
    return_cost_base: ctx.canSeeFinancials ? Number(r.return_cost_base) : 0,
  }));
}

export interface ProductMetrics {
  product_id: string;
  orders: number;
  units_ordered: number;
  units_delivered: number;
  units_returned: number;
  revenue_base: number;
  cogs_base: number;
}

export async function loadProductMetrics(ctx: AppContext, period: Period, marketId: string | null = null) {
  const rows = check(
    await ctx.supabase.rpc("get_product_metrics", { p_org: ctx.org.id, p_from: period.from, p_to: period.to, p_market: marketId }),
  ) as ProductMetrics[];
  return rows.map((r) => ({
    ...r,
    units_ordered: Number(r.units_ordered),
    units_delivered: Number(r.units_delivered),
    units_returned: Number(r.units_returned),
    revenue_base: Number(r.revenue_base),
    cogs_base: ctx.canSeeFinancials ? Number(r.cogs_base) : 0,
  }));
}

// -----------------------------------------------------------------------------
// Stock
// -----------------------------------------------------------------------------
export interface InventoryLevel {
  product_id: string;
  warehouse_id: string;
  market_id: string | null;
  on_hand: number;
  incoming_qty: number;
  next_arrival_at: string | null;
  sold_30d: number;
  avg_daily_sales: number;
  coverage_days: number | null;
  safety_stock: number;
  needs_reorder: boolean;
  is_out_of_stock: boolean;
}

export const loadInventory = cache(async (ctx: AppContext) => {
  const rows = check(
    await ctx.supabase
      .from("v_inventory_levels")
      .select("product_id, warehouse_id, market_id, on_hand, incoming_qty, next_arrival_at, sold_30d, avg_daily_sales, coverage_days, safety_stock, needs_reorder, is_out_of_stock")
      .eq("organization_id", ctx.org.id),
  ) as InventoryLevel[];
  return rows.map((r) => ({
    ...r,
    on_hand: Number(r.on_hand),
    incoming_qty: Number(r.incoming_qty),
    sold_30d: Number(r.sold_30d),
    avg_daily_sales: Number(r.avg_daily_sales),
    coverage_days: r.coverage_days == null ? null : Number(r.coverage_days),
    safety_stock: Number(r.safety_stock),
  }));
});

// -----------------------------------------------------------------------------
// Trésorerie (réservé aux rôles financiers — la RLS renvoie du vide sinon)
// -----------------------------------------------------------------------------
export interface CashBalance {
  account_id: string;
  name: string;
  type: string;
  currency_code: string;
  balance: number;
  balance_base: number | null;
  last_remittance_at: string | null;
}

export const loadCashBalances = cache(async (ctx: AppContext) => {
  if (!ctx.canSeeFinancials) return [] as CashBalance[];
  const rows = check(
    await ctx.supabase
      .from("v_cash_balances")
      .select("account_id, name, type, currency_code, balance, balance_base, last_remittance_at")
      .eq("organization_id", ctx.org.id),
  ) as CashBalance[];
  return rows.map((r) => ({ ...r, balance: Number(r.balance), balance_base: r.balance_base == null ? null : Number(r.balance_base) }));
});

export const loadReceivablesAging = cache(async (ctx: AppContext) => {
  if (!ctx.canSeeFinancials) return [];
  const rows = check(await ctx.supabase.rpc("get_receivables_aging", { p_org: ctx.org.id })) as {
    bucket: string;
    orders: number;
    amount_base: number;
  }[];
  return rows.map((r) => ({ ...r, amount_base: Number(r.amount_base) }));
});

export async function loadCashHistory(ctx: AppContext, period: Period) {
  const rows = check(
    await ctx.supabase.rpc("get_cash_history", { p_org: ctx.org.id, p_from: period.from, p_to: period.to }),
  ) as { day: string; available_base: number; in_transit_base: number }[];
  return rows.map((r) => ({ day: String(r.day).slice(0, 10), available: Number(r.available_base), inTransit: Number(r.in_transit_base) }));
}

export async function loadExpenses(ctx: AppContext, period: Period) {
  if (!ctx.canSeeFinancials) return [];
  const rows = check(
    await ctx.supabase.rpc("get_expenses_summary", { p_org: ctx.org.id, p_from: period.from, p_to: period.to }),
  ) as { category: string; amount_base: number }[];
  return rows.map((r) => ({ ...r, amount_base: Number(r.amount_base) })).sort((a, b) => b.amount_base - a.amount_base);
}

/** Valeurs instantanées utilisées par les règles d'alerte. */
export async function loadAlertSnapshot(ctx: AppContext) {
  const [inventory, balances, aging] = await Promise.all([loadInventory(ctx), loadCashBalances(ctx), loadReceivablesAging(ctx)]);
  const coverages = inventory.filter((i) => i.sold_30d > 0 && i.coverage_days != null).map((i) => i.coverage_days as number);
  return {
    stock_coverage_days: coverages.length ? Math.min(...coverages) : null,
    cash_in_transit: ctx.canSeeFinancials
      ? balances.filter((b) => b.type === "carrier_wallet").reduce((s, b) => s + (b.balance_base ?? 0), 0)
      : null,
    receivables_overdue: ctx.canSeeFinancials
      ? aging.filter((a) => a.bucket !== "not_due").reduce((s, a) => s + a.amount_base, 0)
      : null,
  };
}

/** Lignes nécessaires à l'évaluation des alertes (2 × la plus grande fenêtre). */
export async function loadAlertRows(ctx: AppContext, maxWindow: number) {
  return loadMetrics(ctx, addDays(ctx.today, -(2 * maxWindow + 1)), ctx.today);
}
