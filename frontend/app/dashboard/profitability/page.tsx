import type { Metadata } from "next";
import { Badge, Card, DataTable, Forbidden, KpiCard, KpiGrid, PageHeader, Waterfall } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import { loadDimensions, loadExpenses, loadPeriodMetrics, loadProductMetrics, readFilters, type SearchParams } from "@ceo/backend/server/data";
import type { Kpis } from "@ceo/backend/core/kpi/metrics";
import { breakdown, makeDelta, periodCaption, periodKpis } from "@/lib/view";

export const metadata: Metadata = { title: "Profitability" };

export default async function ProfitabilityPage({ searchParams }: { searchParams: SearchParams }) {
  const ctx = await getPageContext();
  const t = ctx.dict;
  if (!ctx.canSeeFinancials) return <Forbidden title={t.errors.forbidden} text={t.errors.forbiddenText} />;

  const f = await readFilters(ctx, searchParams);
  const fmt = ctx.fmt;
  const [rows, dims, expenses, products] = await Promise.all([
    loadPeriodMetrics(ctx, f.period),
    loadDimensions(ctx),
    loadExpenses(ctx, f.period),
    loadProductMetrics(ctx, f.period, f.marketId),
  ]);
  const { rows: current, kpis, prev } = periodKpis(rows, f);
  // Les charges fixes ne sont imputées qu'à la vue globale (pas de clé de répartition par marché)
  const fixed = f.marketId ? 0 : expenses.reduce((s, e) => s + e.amount_base, 0);
  const operating = kpis.contribution - fixed;
  const vs = t.period.vsPrevious;

  const steps = [
    { key: "revenue", label: t.kpi.revenue, value: kpis.revenue, kind: "total" as const },
    { key: "cogs", label: `− ${t.kpi.cogs}`, value: kpis.cogs, kind: "cost" as const },
    { key: "logistics", label: `− ${t.kpi.logistics}`, value: kpis.logistics, kind: "cost" as const },
    { key: "returns", label: `− ${t.kpi.returnCost}`, value: kpis.returnCost, kind: "cost" as const },
    { key: "commission", label: `− ${t.kpi.commissions}`, value: kpis.commission, kind: "cost" as const },
    { key: "spend", label: `− ${t.kpi.spend}`, value: kpis.spend, kind: "cost" as const },
    { key: "contribution", label: t.kpi.contribution, value: kpis.contribution, kind: "subtotal" as const },
    ...(f.marketId
      ? []
      : [
          { key: "fixed", label: `− ${t.profitability.fixedCosts}`, value: fixed, kind: "cost" as const },
          { key: "operating", label: t.profitability.operatingResult, value: operating, kind: "subtotal" as const },
        ]),
  ].map((s) => ({ ...s, display: fmt.money(s.value) }));

  const marginColumns = <T extends { kpis: Kpis }>() => [
    { key: "revenue", header: t.kpi.revenue, align: "right" as const, cell: (r: T) => fmt.money(r.kpis.revenue) },
    { key: "cogs", header: t.kpi.cogs, align: "right" as const, cell: (r: T) => fmt.money(r.kpis.cogs) },
    { key: "logistics", header: t.kpi.logistics, align: "right" as const, cell: (r: T) => fmt.money(r.kpis.logistics + r.kpis.returnCost) },
    { key: "acq", header: `${t.kpi.spend} + ${t.kpi.commissions}`, align: "right" as const, cell: (r: T) => fmt.money(r.kpis.spend + r.kpis.commission) },
    {
      key: "contrib",
      header: t.kpi.contribution,
      align: "right" as const,
      cell: (r: T) => <span className={r.kpis.contribution < 0 ? "font-medium text-critical-text" : "font-medium text-ink"}>{fmt.money(r.kpis.contribution)}</span>,
    },
    {
      key: "pct",
      header: t.kpi.contributionPct,
      align: "right" as const,
      cell: (r: T) => <Badge tone={(r.kpis.contributionPct ?? 0) < 0 ? "critical" : "neutral"}>{fmt.pct(r.kpis.contributionPct, 0)}</Badge>,
    },
  ];

  const markets = breakdown(current, "marketId", dims.marketById, t.common.unknown);
  const channels = breakdown(current, "channelId", dims.channelById, t.common.unknown);
  const productRows = products
    .filter((p) => p.revenue_base > 0)
    .map((p) => ({
      ...p,
      name: dims.productById.get(p.product_id)?.name ?? t.common.unknown,
      margin: p.revenue_base - p.cogs_base,
      marginPct: p.revenue_base > 0 ? (p.revenue_base - p.cogs_base) / p.revenue_base : null,
      returnRate: p.units_delivered + p.units_returned > 0 ? p.units_returned / (p.units_delivered + p.units_returned) : null,
    }))
    .sort((a, b) => b.margin - a.margin);
  const marketName = f.marketId ? dims.marketById.get(f.marketId)?.name : null;

  return (
    <>
      <PageHeader title={t.profitability.title} subtitle={periodCaption(ctx, f, marketName)} />

      <KpiGrid>
        <KpiCard label={t.kpi.revenue} value={fmt.moneyCompact(kpis.revenue)} delta={makeDelta(ctx, kpis.revenue, prev.revenue)} caption={vs} />
        <KpiCard label={t.kpi.grossMargin} value={fmt.moneyCompact(kpis.grossMargin)} caption={fmt.pct(kpis.grossMarginPct, 0)} delta={makeDelta(ctx, kpis.grossMargin, prev.grossMargin)} />
        <KpiCard label={t.kpi.contribution} value={fmt.moneyCompact(kpis.contribution)} delta={makeDelta(ctx, kpis.contribution, prev.contribution)} caption={vs} />
        <KpiCard label={t.kpi.contributionPct} value={fmt.pct(kpis.contributionPct)} delta={makeDelta(ctx, kpis.contributionPct, prev.contributionPct, { mode: "points" })} />
        <KpiCard label={t.kpi.cpa} value={fmt.money(kpis.cpa)} delta={makeDelta(ctx, kpis.cpa, prev.cpa, { goodWhen: "down" })} />
        {!f.marketId && <KpiCard label={t.profitability.operatingResult} value={fmt.moneyCompact(operating)} />}
      </KpiGrid>

      <Card title={t.profitability.waterfall} subtitle={t.profitability.note}>
        <Waterfall steps={steps} />
      </Card>

      <div className="grid gap-4 2xl:grid-cols-2">
        {!f.marketId && (
          <Card title={t.profitability.byMarket}>
            <DataTable
              rows={markets}
              rowKey={(r) => r.id}
              empty={t.common.noData}
              columns={[{ key: "name", header: t.sales.market, cell: (r) => <span className="font-medium text-ink">{r.name}</span> }, ...marginColumns<(typeof markets)[number]>()]}
            />
          </Card>
        )}
        <Card title={t.profitability.byChannel}>
          <DataTable
            rows={channels}
            rowKey={(r) => r.id}
            empty={t.common.noData}
            columns={[{ key: "name", header: t.sales.channel, cell: (r) => <span className="font-medium text-ink">{r.name}</span> }, ...marginColumns<(typeof channels)[number]>()]}
          />
        </Card>
      </div>

      <Card title={t.profitability.byProduct}>
        <DataTable
          rows={productRows}
          rowKey={(r) => r.product_id}
          empty={t.common.noData}
          columns={[
            { key: "name", header: t.profitability.product, cell: (r) => <span className="font-medium text-ink">{r.name}</span> },
            { key: "units", header: t.profitability.units, align: "right", cell: (r) => fmt.number(r.units_delivered) },
            { key: "ret", header: t.kpi.returnRate, align: "right", cell: (r) => fmt.pct(r.returnRate, 0) },
            { key: "revenue", header: t.kpi.revenue, align: "right", cell: (r) => fmt.money(r.revenue_base) },
            { key: "cogs", header: t.kpi.cogs, align: "right", cell: (r) => fmt.money(r.cogs_base) },
            { key: "margin", header: t.kpi.grossMargin, align: "right", cell: (r) => <span className="font-medium text-ink">{fmt.money(r.margin)}</span> },
            { key: "pct", header: "%", align: "right", cell: (r) => fmt.pct(r.marginPct, 0) },
          ]}
        />
      </Card>
    </>
  );
}
