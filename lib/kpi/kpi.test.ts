import { describe, expect, it } from "vitest";
import { addDays, daysBetween, resolvePeriod, todayInTimeZone } from "../dates";
import { evaluateRules, type AlertRule } from "./alerts";
import { analyzeBottlenecks } from "./bottlenecks";
import {
  bucketSeries,
  computeKpis,
  dailySeries,
  decodeMetricRows,
  emptyTotals,
  filterRows,
  groupTotals,
  maskFinancials,
  relativeChange,
  rollingRatio,
  sumRows,
  type MetricRow,
  type Totals,
} from "./metrics";
import { resolveTargets, type TargetRow } from "./targets";

const row = (day: string, partial: Partial<MetricRow> = {}): MetricRow => ({
  ...emptyTotals(),
  day,
  marketId: "m1",
  channelId: "c1",
  ...partial,
});

describe("dates", () => {
  it("adds days across month and year boundaries", () => {
    expect(addDays("2026-01-31", 1)).toBe("2026-02-01");
    expect(addDays("2026-01-01", -1)).toBe("2025-12-31");
    expect(daysBetween("2026-03-01", "2026-03-31")).toBe(31);
  });

  it("resolves a 30-day period and the previous one of equal length", () => {
    const p = resolvePeriod("30d", "2026-11-19");
    expect(p).toMatchObject({ from: "2026-10-21", to: "2026-11-19", prevFrom: "2026-09-21", prevTo: "2026-10-20", days: 30 });
    expect(daysBetween(p.prevFrom, p.prevTo)).toBe(p.days);
  });

  it("resolves month-to-date and year-to-date", () => {
    expect(resolvePeriod("mtd", "2026-11-19").from).toBe("2026-11-01");
    expect(resolvePeriod("ytd", "2026-11-19").from).toBe("2026-01-01");
  });

  it("computes today in the organization's time zone", () => {
    const instant = new Date("2026-11-19T23:30:00Z");
    expect(todayInTimeZone("Europe/Paris", instant)).toBe("2026-11-20");
    expect(todayInTimeZone("America/Toronto", instant)).toBe("2026-11-19");
  });
});

describe("metrics", () => {
  it("decodes the compact RPC format", () => {
    const [r] = decodeMetricRows([
      ["2026-11-01", "m1", null, 10, 6, 5, 3, 1, 2, 4, "120.5", 30, 10, 2, 1, 15, 1000, 50, 12, 1],
    ]);
    expect(r).toMatchObject({ day: "2026-11-01", marketId: "m1", channelId: null, created: 10, revenue: 120.5, leads: 12, returns: 1 });
  });

  it("computes derived KPIs and guards against division by zero", () => {
    const k = computeKpis({
      ...emptyTotals(),
      created: 100, confirmed: 60, cancelled: 30, deliveries: 40, returns: 10,
      revenue: 4000, cogs: 1000, logistics: 400, returnCost: 50, commission: 50, spend: 500,
      impressions: 10000, clicks: 200, leads: 110,
    });
    expect(k.contribution).toBe(2000);
    expect(k.contributionPct).toBeCloseTo(0.5);
    expect(k.confirmationRate).toBeCloseTo(0.6);
    expect(k.deliveryRate).toBeCloseTo(0.8);
    expect(k.returnRate).toBeCloseTo(0.2);
    expect(k.aov).toBe(100);
    expect(k.cpa).toBe(12.5);
    expect(k.roas).toBe(8);
    expect(k.ctr).toBeCloseTo(0.02);

    const empty = computeKpis(emptyTotals());
    expect(empty.confirmationRate).toBeNull();
    expect(empty.roas).toBeNull();
    expect(empty.cpa).toBeNull();
  });

  it("filters, sums and groups rows", () => {
    const rows = [
      row("2026-11-01", { created: 5, marketId: "m1" }),
      row("2026-11-02", { created: 7, marketId: "m2" }),
      row("2026-11-03", { created: 9, marketId: "m1", channelId: null }),
    ];
    expect(sumRows(filterRows(rows, { marketId: "m1" })).created).toBe(14);
    expect(sumRows(filterRows(rows, { from: "2026-11-02" })).created).toBe(16);
    const byChannel = groupTotals(rows, "channelId");
    expect(byChannel.get("c1")?.created).toBe(12);
    expect(byChannel.get("")?.created).toBe(9);
  });

  it("masks financial costs for restricted roles", () => {
    const [m] = maskFinancials([row("2026-11-01", { revenue: 100, cogs: 40, logistics: 10, commission: 5 })]);
    expect(m).toMatchObject({ revenue: 100, cogs: 0, logistics: 0, commission: 0 });
  });

  it("builds a gap-free daily series and buckets it", () => {
    const series = dailySeries([row("2026-11-02", { deliveries: 3 }), row("2026-11-02", { deliveries: 2 })], "2026-11-01", "2026-11-03");
    expect(series.map((p) => p.deliveries)).toEqual([0, 5, 0]);
    const monthly = bucketSeries(dailySeries([row("2026-10-31", { revenue: 10 }), row("2026-11-01", { revenue: 5 })], "2026-10-30", "2026-11-02"), "month");
    expect(monthly.map((p) => [p.day, p.revenue])).toEqual([["2026-10-01", 10], ["2026-11-01", 5]]);
  });

  it("computes rolling ratios on summed numerators and denominators", () => {
    const series: Totals[] = [
      { ...emptyTotals(), confirmed: 1, created: 10 },
      { ...emptyTotals(), confirmed: 9, created: 10 },
    ];
    const r = rollingRatio(series, (t) => t.confirmed, (t) => t.created, 2);
    expect(r[0]).toBeCloseTo(0.1);
    expect(r[1]).toBeCloseTo(0.5);
  });

  it("computes relative change", () => {
    expect(relativeChange(120, 100)).toBeCloseTo(0.2);
    expect(relativeChange(80, -100)).toBeCloseTo(1.8);
    expect(relativeChange(5, 0)).toBeNull();
  });
});

describe("targets", () => {
  const rows: TargetRow[] = [
    { metric: "orders_delivered", market_id: null, period: "day", target_value: 40, valid_from: "2026-01-01", valid_to: null },
    { metric: "orders_delivered", market_id: null, period: "day", target_value: 50, valid_from: "2026-06-01", valid_to: null },
    { metric: "orders_delivered", market_id: "m1", period: "day", target_value: 20, valid_from: "2026-01-01", valid_to: null },
    { metric: "delivery_rate", market_id: null, period: "week", target_value: 70, valid_from: "2026-01-01", valid_to: null },
  ];

  it("picks the latest valid target and converts rates to fractions", () => {
    const t = resolveTargets(rows, "2026-11-19");
    expect(t.ordersDeliveredPerDay).toBe(50);
    expect(t.deliveryRate).toBeCloseTo(0.7);
    expect(t.confirmationRate).toBeNull();
    expect(resolveTargets(rows, "2026-03-01").ordersDeliveredPerDay).toBe(40);
  });

  it("prefers a market-specific target", () => {
    expect(resolveTargets(rows, "2026-11-19", "m1").ordersDeliveredPerDay).toBe(20);
  });
});

describe("bottlenecks", () => {
  const kpis = computeKpis({
    ...emptyTotals(),
    created: 3000, confirmed: 1800, shipped: 1650, delivered: 1000, returned: 450,
    deliveries: 1000, returns: 450, revenue: 30000, spend: 6000,
  });

  it("ranks funnel steps by lost deliveries per day", () => {
    const result = analyzeBottlenecks({
      kpis,
      days: 30,
      targets: { ordersDeliveredPerDay: 50, deliveryRate: 0.75, confirmationRate: 0.7, contributionPerMonth: null },
    });
    // confirmation : 100 cmd/j × 10 pts × 91,7 % expédiées × 69 % livrées ≈ 6,3
    // volume : écart de 16,7 livraisons/j moins les gains de conversion ≈ 7,4
    expect(result.map((b) => b.kind)).toEqual(["volume", "confirmation", "delivery"]);
    expect(result[1].impactPerDay).toBeCloseTo(6.32, 1);
    const delivery = result.find((b) => b.kind === "delivery")!;
    // (1000 + 450) / 30 × (0.75 − 0.6897) ≈ 2.92 livraisons/jour
    expect(delivery.impactPerDay).toBeCloseTo(2.92, 1);
    const volume = result.find((b) => b.kind === "volume")!;
    expect(volume.extraOrdersPerDay).toBeGreaterThan(0);
  });

  it("returns nothing when targets are met", () => {
    expect(
      analyzeBottlenecks({
        kpis,
        days: 30,
        targets: { ordersDeliveredPerDay: 10, deliveryRate: 0.5, confirmationRate: 0.5, contributionPerMonth: null },
      }),
    ).toEqual([]);
  });

  it("flags unprofitable markets only when financials are visible", () => {
    const byMarket = new Map<string, Totals>([
      ["good", { ...emptyTotals(), revenue: 1000, cogs: 200 }],
      ["bad", { ...emptyTotals(), revenue: 1000, cogs: 600, spend: 600 }],
    ]);
    const targets = { ordersDeliveredPerDay: null, deliveryRate: null, confirmationRate: null, contributionPerMonth: null };
    const visible = analyzeBottlenecks({ kpis, days: 30, targets, byMarket });
    expect(visible).toHaveLength(1);
    expect(visible[0]).toMatchObject({ kind: "unprofitable", marketId: "bad", contribution: -200 });
    expect(analyzeBottlenecks({ kpis, days: 30, targets, byMarket, includeFinancials: false })).toEqual([]);
  });
});

describe("alerts", () => {
  const today = "2026-11-19";
  const rule = (partial: Partial<AlertRule>): AlertRule => ({
    id: "r", name: "r", metric: "delivery_rate", market_id: null, operator: "lt",
    threshold: 60, window_days: 7, severity: "critical", is_enabled: true, ...partial,
  });
  // 14 jours : semaine précédente bonne (80 %), semaine récente dégradée (50 %)
  const rows: MetricRow[] = [];
  for (let i = 1; i <= 14; i++) {
    const day = addDays(today, -i);
    rows.push(row(day, i <= 7 ? { deliveries: 5, returns: 5, revenue: 100, spend: 80 } : { deliveries: 8, returns: 2, revenue: 100, spend: 20 }));
  }
  rows.push(row(today, { deliveries: 0, returns: 10 })); // jour en cours : ignoré

  it("evaluates threshold rules on the window, excluding today", () => {
    const [e] = evaluateRules([rule({})], rows, today);
    expect(e.value).toBeCloseTo(50);
    expect(e.triggered).toBe(true);
  });

  it("evaluates drop_pct against the previous window", () => {
    const [e] = evaluateRules([rule({ operator: "drop_pct", threshold: 25 })], rows, today);
    expect(e.previous).toBeCloseTo(80);
    expect(e.triggered).toBe(true); // 80 → 50 = −37,5 %
  });

  it("uses snapshot metrics and sorts triggered critical first", () => {
    const evaluated = evaluateRules(
      [
        rule({ id: "a", metric: "roas", operator: "lt", threshold: 0.5, severity: "warning" }),
        rule({ id: "b", metric: "cash_in_transit", operator: "gt", threshold: 1000, severity: "warning" }),
        rule({ id: "c", severity: "critical" }),
        rule({ id: "d", is_enabled: false }),
      ],
      rows,
      today,
      { cash_in_transit: 5000 },
    );
    expect(evaluated.map((e) => [e.rule.id, e.triggered])).toEqual([["c", true], ["b", true], ["a", false]]);
  });
});
