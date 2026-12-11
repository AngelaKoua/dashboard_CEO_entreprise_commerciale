import type { Metadata } from "next";
import Link from "next/link";
import { TrendChart } from "@/components/charts";
import { Badge, Card, DataTable, KpiCard, KpiGrid, PageHeader } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import { loadDimensions, loadPeriodMetrics, loadRecentOrders, readFilters, type SearchParams } from "@ceo/backend/server/data";
import { dailySeries, rollingRatio } from "@ceo/backend/core/kpi/metrics";
import { breakdown, makeDelta, periodCaption, periodKpis } from "@/lib/view";

export const metadata: Metadata = { title: "Sales" };

const STATUS_TONE = {
  pending: "neutral",
  confirmed: "brand",
  shipped: "brand",
  delivered: "good",
  returned: "warning",
  cancelled: "critical",
} as const;

export default async function SalesPage({ searchParams }: { searchParams: SearchParams }) {
  const ctx = await getPageContext();
  const f = await readFilters(ctx, searchParams);
  const sp = await searchParams;
  const page = Math.max(0, Number(sp.page ?? 0) || 0);
  const t = ctx.dict;
  const fmt = ctx.fmt;

  const [rows, dims, orders] = await Promise.all([loadPeriodMetrics(ctx, f.period), loadDimensions(ctx), loadRecentOrders(ctx, f, page)]);
  const { rows: current, kpis, prev } = periodKpis(rows, f);
  const vs = t.period.vsPrevious;

  // Taux glissants sur 7 jours, calculés jour par jour
  const daily = dailySeries(current, f.period.from, f.period.to);
  const conf = rollingRatio(daily, (d) => d.confirmed, (d) => d.created);
  const deliv = rollingRatio(daily, (d) => d.deliveries, (d) => d.deliveries + d.returns);
  const rateData = daily.map((d, i) => ({ day: d.day, confirmation: conf[i], delivery: deliv[i] }));

  const channels = breakdown(current, "channelId", dims.channelById, t.common.unknown);
  const marketName = f.marketId ? dims.marketById.get(f.marketId)?.name : null;
  const pageQuery = (p: number) => {
    const q = new URLSearchParams();
    for (const [k, v] of Object.entries(sp)) if (typeof v === "string" && k !== "page") q.set(k, v);
    q.set("page", String(p));
    return `?${q.toString()}`;
  };

  return (
    <>
      <PageHeader title={t.sales.title} subtitle={periodCaption(ctx, f, marketName)} />

      <KpiGrid>
        <KpiCard label={t.kpi.ordersCreated} value={fmt.compact(kpis.created)} delta={makeDelta(ctx, kpis.created, prev.created)} caption={vs} />
        <KpiCard label={t.kpi.confirmationRate} value={fmt.pct(kpis.confirmationRate)} delta={makeDelta(ctx, kpis.confirmationRate, prev.confirmationRate, { mode: "points" })} />
        <KpiCard label={t.kpi.cancellationRate} value={fmt.pct(kpis.cancellationRate)} delta={makeDelta(ctx, kpis.cancellationRate, prev.cancellationRate, { mode: "points", goodWhen: "down" })} />
        <KpiCard label={t.kpi.deliveryRate} value={fmt.pct(kpis.deliveryRate)} hint={t.kpi.deliveryRateHint} delta={makeDelta(ctx, kpis.deliveryRate, prev.deliveryRate, { mode: "points" })} />
        <KpiCard label={t.kpi.endToEnd} value={fmt.pct(kpis.endToEndRate)} delta={makeDelta(ctx, kpis.endToEndRate, prev.endToEndRate, { mode: "points" })} />
        <KpiCard label={t.kpi.aov} value={fmt.money(kpis.aov)} delta={makeDelta(ctx, kpis.aov, prev.aov)} caption={vs} />
      </KpiGrid>

      <Card title={t.sales.ratesTrend}>
        <TrendChart
          data={rateData}
          series={[
            { key: "confirmation", label: t.kpi.confirmationRate, color: "var(--series-1)" },
            { key: "delivery", label: t.kpi.deliveryRate, color: "var(--series-2)" },
          ]}
          valueFormat="pct"
          locale={ctx.locale}
          currency={ctx.org.base_currency}
        />
      </Card>

      <Card title={t.sales.byChannel}>
        <DataTable
          rows={channels}
          rowKey={(r) => r.id}
          empty={t.common.noData}
          columns={[
            { key: "name", header: t.sales.channel, cell: (r) => <span className="font-medium text-ink">{r.name}</span> },
            { key: "orders", header: t.kpi.ordersCreated, align: "right", cell: (r) => fmt.number(r.kpis.created) },
            { key: "share", header: "%", align: "right", cell: (r) => fmt.pct(kpis.created ? r.kpis.created / kpis.created : null, 0) },
            { key: "conf", header: t.kpi.confirmationRate, align: "right", cell: (r) => fmt.pct(r.kpis.confirmationRate, 0) },
            { key: "deliv", header: t.kpi.deliveryRate, align: "right", cell: (r) => fmt.pct(r.kpis.deliveryRate, 0) },
            { key: "e2e", header: t.kpi.endToEnd, align: "right", cell: (r) => fmt.pct(r.kpis.endToEndRate, 0) },
            { key: "revenue", header: t.kpi.revenue, align: "right", cell: (r) => fmt.money(r.kpis.revenue) },
          ]}
        />
      </Card>

      <Card title={t.sales.recentOrders}>
        <DataTable
          rows={orders.rows}
          rowKey={(r) => r.id}
          empty={t.common.noData}
          columns={[
            { key: "n", header: t.sales.orderNumber, cell: (r) => <span className="font-mono text-xs text-ink">{r.order_number}</span> },
            { key: "date", header: t.sales.date, cell: (r) => fmt.dateTime(r.ordered_at) },
            { key: "customer", header: t.sales.customer, cell: (r) => r.customer?.name ?? "—" },
            { key: "market", header: t.sales.market, cell: (r) => (r.market_id ? dims.marketById.get(r.market_id)?.name : "—") },
            { key: "channel", header: t.sales.channel, cell: (r) => (r.channel_id ? dims.channelById.get(r.channel_id)?.name : "—") },
            {
              key: "status",
              header: t.sales.status,
              cell: (r) => <Badge tone={STATUS_TONE[r.status as keyof typeof STATUS_TONE] ?? "neutral"}>{t.sales.statuses[r.status as keyof typeof t.sales.statuses] ?? r.status}</Badge>,
            },
            { key: "payment", header: t.sales.payment, cell: (r) => t.sales.paymentStatuses[r.payment_status as keyof typeof t.sales.paymentStatuses] ?? r.payment_status },
            {
              key: "amount",
              header: t.sales.amount,
              align: "right",
              cell: (r) =>
                new Intl.NumberFormat(ctx.locale === "fr" ? "fr-FR" : "en-US", { style: "currency", currency: r.currency_code, maximumFractionDigits: 2 }).format(r.total_amount),
            },
          ]}
        />
        <div className="mt-4 flex items-center justify-end gap-2 text-sm">
          {page > 0 && (
            <Link href={pageQuery(page - 1)} className="rounded-md border border-line px-3 py-1 text-ink-2 hover:bg-surface-2">
              {t.common.previousPage}
            </Link>
          )}
          {(page + 1) * 15 < orders.total && (
            <Link href={pageQuery(page + 1)} className="rounded-md border border-line px-3 py-1 text-ink-2 hover:bg-surface-2">
              {t.common.nextPage}
            </Link>
          )}
        </div>
      </Card>
    </>
  );
}
