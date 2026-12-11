import type { Metadata } from "next";
import { BarList, Card, DataTable, KpiCard, KpiGrid, PageHeader } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import { loadCarrierMetrics, loadDimensions, loadPeriodMetrics, readFilters, type SearchParams } from "@ceo/backend/server/data";
import { interpolate } from "@/lib/i18n";
import { breakdown, makeDelta, periodCaption, periodKpis } from "@/lib/view";

export const metadata: Metadata = { title: "Logistics" };

export default async function LogisticsPage({ searchParams }: { searchParams: SearchParams }) {
  const ctx = await getPageContext();
  const f = await readFilters(ctx, searchParams);
  const t = ctx.dict;
  const fmt = ctx.fmt;
  const fin = ctx.canSeeFinancials;

  const [rows, dims, carriers] = await Promise.all([loadPeriodMetrics(ctx, f.period), loadDimensions(ctx), loadCarrierMetrics(ctx, f.period, f.marketId)]);
  const { rows: current, kpis, prev } = periodKpis(rows, f);

  const carrierRows = carriers
    .map((c) => {
      const resolved = c.delivered + c.returned;
      return {
        ...c,
        name: dims.carrierById.get(c.carrier_id)?.name ?? t.common.unknown,
        deliveryRate: resolved > 0 ? c.delivered / resolved : null,
        costPerParcel: resolved > 0 ? (c.logistics_cost_base + c.return_cost_base) / resolved : null,
      };
    })
    .sort((a, b) => b.shipped - a.shipped);

  const totals = carrierRows.reduce(
    (acc, c) => ({
      inTransit: acc.inTransit + c.in_transit,
      hours: acc.hours + (c.avg_hours_to_deliver ?? 0) * c.delivered,
      delivered: acc.delivered + c.delivered,
    }),
    { inTransit: 0, hours: 0, delivered: 0 },
  );
  const avgDays = totals.delivered > 0 ? totals.hours / totals.delivered / 24 : null;
  const costPerParcel = kpis.deliveries + kpis.returns > 0 ? (kpis.logistics + kpis.returnCost) / (kpis.deliveries + kpis.returns) : null;
  const prevCostPerParcel = prev.deliveries + prev.returns > 0 ? (prev.logistics + prev.returnCost) / (prev.deliveries + prev.returns) : null;

  const markets = breakdown(current, "marketId", dims.marketById, t.common.unknown).filter((m) => m.kpis.deliveryRate != null);
  const marketName = f.marketId ? dims.marketById.get(f.marketId)?.name : null;

  return (
    <>
      <PageHeader title={t.logistics.title} subtitle={periodCaption(ctx, f, marketName)} />

      <KpiGrid>
        <KpiCard label={t.logistics.shipped} value={fmt.compact(kpis.shipped)} delta={makeDelta(ctx, kpis.shipped, prev.shipped)} caption={t.period.vsPrevious} />
        <KpiCard label={t.kpi.deliveries} value={fmt.compact(kpis.deliveries)} delta={makeDelta(ctx, kpis.deliveries, prev.deliveries)} />
        <KpiCard label={t.kpi.deliveryRate} value={fmt.pct(kpis.deliveryRate)} hint={t.kpi.deliveryRateHint} delta={makeDelta(ctx, kpis.deliveryRate, prev.deliveryRate, { mode: "points" })} />
        <KpiCard label={t.kpi.returnRate} value={fmt.pct(kpis.returnRate)} delta={makeDelta(ctx, kpis.returnRate, prev.returnRate, { mode: "points", goodWhen: "down" })} />
        <KpiCard label={t.logistics.avgDeliveryTime} value={avgDays == null ? "—" : interpolate(t.logistics.days, { n: fmt.number(avgDays, 1) })} caption={`${t.logistics.inTransit} : ${fmt.number(totals.inTransit)}`} />
        {fin && <KpiCard label={t.logistics.costPerDelivery} value={fmt.money(costPerParcel)} delta={makeDelta(ctx, costPerParcel, prevCostPerParcel, { goodWhen: "down" })} />}
      </KpiGrid>

      <div className="grid gap-4 xl:grid-cols-3">
        <Card title={t.logistics.carrier} subtitle={t.logistics.cohortNote} className="xl:col-span-2">
          <DataTable
            rows={carrierRows}
            rowKey={(r) => r.carrier_id}
            empty={t.common.noData}
            columns={[
              { key: "name", header: t.logistics.carrier, cell: (r) => <span className="font-medium text-ink">{r.name}</span> },
              { key: "shipped", header: t.logistics.shipped, align: "right", cell: (r) => fmt.number(r.shipped) },
              { key: "delivered", header: t.funnel.delivered, align: "right", cell: (r) => fmt.number(r.delivered) },
              { key: "returned", header: t.funnel.returned, align: "right", cell: (r) => fmt.number(r.returned) },
              { key: "transit", header: t.logistics.inTransit, align: "right", cell: (r) => fmt.number(r.in_transit) },
              { key: "rate", header: t.kpi.deliveryRate, align: "right", cell: (r) => fmt.pct(r.deliveryRate, 0) },
              {
                key: "time",
                header: t.logistics.avgDeliveryTime,
                align: "right",
                cell: (r) => (r.avg_hours_to_deliver == null ? "—" : interpolate(t.logistics.days, { n: fmt.number(r.avg_hours_to_deliver / 24, 1) })),
              },
              ...(fin
                ? [{ key: "cost", header: t.logistics.costPerDelivery, align: "right" as const, cell: (r: (typeof carrierRows)[number]) => fmt.money(r.costPerParcel) }]
                : []),
            ]}
          />
        </Card>
        <Card title={t.logistics.byMarket}>
          <BarList
            items={markets.map((m) => ({
              key: m.id,
              label: m.name,
              value: m.kpis.deliveryRate ?? 0,
              display: fmt.pct(m.kpis.deliveryRate, 0),
              detail: `${fmt.number(m.kpis.deliveries)} / ${fmt.number(m.kpis.deliveries + m.kpis.returns)}`,
            }))}
          />
        </Card>
      </div>
    </>
  );
}
