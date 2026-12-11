import type { Metadata } from "next";
import { TrendChart } from "@/components/charts";
import { Card, DataTable, EmptyState, KpiCard, KpiGrid, PageHeader } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import { loadDimensions, loadPeriodMetrics, readFilters, type SearchParams } from "@ceo/backend/server/data";
import { dailySeries, rollingRatio } from "@ceo/backend/core/kpi/metrics";
import { breakdown, chartSeries, makeDelta, periodCaption, periodKpis } from "@/lib/view";

export const metadata: Metadata = { title: "Marketing" };

export default async function MarketingPage({ searchParams }: { searchParams: SearchParams }) {
  const ctx = await getPageContext();
  const f = await readFilters(ctx, searchParams);
  const t = ctx.dict;
  const fmt = ctx.fmt;

  const [rows, dims] = await Promise.all([loadPeriodMetrics(ctx, f.period), loadDimensions(ctx)]);
  const { rows: current, kpis, prev } = periodKpis(rows, f);
  const { bucket, points } = chartSeries(current, f);
  const daily = dailySeries(current, f.period.from, f.period.to);
  const cpa = rollingRatio(daily, (d) => d.spend, (d) => d.deliveries);
  const channels = breakdown(current, "channelId", dims.channelById, t.common.unknown);
  const fin = ctx.canSeeFinancials;
  const marketName = f.marketId ? dims.marketById.get(f.marketId)?.name : null;
  const vs = t.period.vsPrevious;

  return (
    <>
      <PageHeader title={t.marketing.title} subtitle={periodCaption(ctx, f, marketName)} />

      <KpiGrid>
        <KpiCard label={t.kpi.spend} value={fmt.moneyCompact(kpis.spend)} delta={makeDelta(ctx, kpis.spend, prev.spend, { goodWhen: "down" })} caption={vs} />
        <KpiCard label={t.kpi.leads} value={fmt.compact(kpis.leads)} delta={makeDelta(ctx, kpis.leads, prev.leads)} />
        <KpiCard label={t.kpi.cpl} value={fmt.money(kpis.cpl)} delta={makeDelta(ctx, kpis.cpl, prev.cpl, { goodWhen: "down" })} />
        <KpiCard label={t.kpi.costPerOrder} value={fmt.money(kpis.costPerOrder)} delta={makeDelta(ctx, kpis.costPerOrder, prev.costPerOrder, { goodWhen: "down" })} />
        <KpiCard label={t.kpi.cpa} value={fmt.money(kpis.cpa)} delta={makeDelta(ctx, kpis.cpa, prev.cpa, { goodWhen: "down" })} />
        <KpiCard label={t.kpi.roas} value={fmt.ratio(kpis.roas)} delta={makeDelta(ctx, kpis.roas, prev.roas)} caption={`${t.kpi.ctr} ${fmt.pct(kpis.ctr, 2)}`} />
      </KpiGrid>

      {kpis.spend === 0 ? (
        <Card>
          <EmptyState>{t.marketing.noSpend}</EmptyState>
        </Card>
      ) : (
        <div className="grid gap-4 xl:grid-cols-2">
          <Card title={t.marketing.spendTrend}>
            <TrendChart
              kind="bar"
              data={points.map((p) => ({ day: p.day, spend: p.spend }))}
              series={[{ key: "spend", label: t.kpi.spend, color: "var(--series-1)" }]}
              valueFormat="money"
              locale={ctx.locale}
              currency={ctx.org.base_currency}
              bucket={bucket}
            />
          </Card>
          <Card title={t.marketing.cpaTrend}>
            <TrendChart
              data={daily.map((d, i) => ({ day: d.day, cpa: cpa[i] }))}
              series={[{ key: "cpa", label: t.kpi.cpa, color: "var(--series-2)" }]}
              valueFormat="money"
              locale={ctx.locale}
              currency={ctx.org.base_currency}
            />
          </Card>
        </div>
      )}

      <Card title={t.marketing.byChannel}>
        <DataTable
          rows={channels}
          rowKey={(r) => r.id}
          empty={t.common.noData}
          columns={[
            { key: "name", header: t.marketing.channel, cell: (r) => <span className="font-medium text-ink">{r.name}</span> },
            { key: "spend", header: t.kpi.spend, align: "right", cell: (r) => fmt.money(r.kpis.spend) },
            { key: "leads", header: t.kpi.leads, align: "right", cell: (r) => fmt.number(r.kpis.leads) },
            { key: "orders", header: t.kpi.ordersCreated, align: "right", cell: (r) => fmt.number(r.kpis.created) },
            { key: "deliveries", header: t.kpi.deliveries, align: "right", cell: (r) => fmt.number(r.kpis.deliveries) },
            { key: "cpl", header: t.kpi.cpl, align: "right", cell: (r) => fmt.money(r.kpis.cpl) },
            { key: "cpa", header: t.kpi.cpa, align: "right", cell: (r) => fmt.money(r.kpis.cpa) },
            { key: "roas", header: t.kpi.roas, align: "right", cell: (r) => fmt.ratio(r.kpis.roas) },
            ...(fin
              ? [
                  {
                    key: "after",
                    header: t.marketing.afterAds,
                    align: "right" as const,
                    cell: (r: (typeof channels)[number]) => (
                      <span className={r.kpis.contribution < 0 ? "font-medium text-critical-text" : "font-medium text-ink"}>{fmt.money(r.kpis.contribution)}</span>
                    ),
                  },
                ]
              : []),
          ]}
        />
      </Card>
    </>
  );
}
