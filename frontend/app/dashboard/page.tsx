import Link from "next/link";
import { TrendChart } from "@/components/charts";
import { Badge, BarList, Card, DataTable, EmptyState, KpiCard, KpiGrid, PageHeader, StatusBadge } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import {
  loadAlertRows,
  loadAlertRules,
  loadAlertSnapshot,
  loadDimensions,
  loadPeriodMetrics,
  loadTargets,
  readFilters,
  type SearchParams,
} from "@ceo/backend/server/data";
import { interpolate } from "@/lib/i18n";
import { evaluateRules, maxWindow } from "@ceo/backend/core/kpi/alerts";
import { analyzeBottlenecks } from "@ceo/backend/core/kpi/bottlenecks";
import { groupTotals } from "@ceo/backend/core/kpi/metrics";
import { breakdown, chartSeries, makeDelta, periodCaption, periodKpis } from "@/lib/view";

export default async function OverviewPage({ searchParams }: { searchParams: SearchParams }) {
  const ctx = await getPageContext();
  const f = await readFilters(ctx, searchParams);
  const t = ctx.dict;
  const fmt = ctx.fmt;

  const [rows, dims, targets, rules, snapshot] = await Promise.all([
    loadPeriodMetrics(ctx, f.period),
    loadDimensions(ctx),
    loadTargets(ctx, f.marketId),
    loadAlertRules(ctx),
    loadAlertSnapshot(ctx),
  ]);
  const alertRows = await loadAlertRows(ctx, maxWindow(rules));

  const { rows: current, kpis, prev } = periodKpis(rows, f);
  const { bucket, points } = chartSeries(current, f);
  const days = f.period.days;
  const fin = ctx.canSeeFinancials;

  const deliveriesPerDay = kpis.deliveries / days;
  const target = targets.ordersDeliveredPerDay;

  const bottlenecks = analyzeBottlenecks({
    kpis,
    days,
    targets,
    byMarket: f.marketId ? undefined : groupTotals(current, "marketId"),
    includeFinancials: fin,
  }).slice(0, 4);

  const alerts = evaluateRules(rules, alertRows, ctx.today, snapshot).filter((a) => a.triggered);
  const markets = breakdown(current, "marketId", dims.marketById, t.common.unknown);
  const marketName = f.marketId ? dims.marketById.get(f.marketId)?.name : null;
  const vs = t.period.vsPrevious;

  return (
    <>
      <PageHeader title={t.overview.title} subtitle={periodCaption(ctx, f, marketName)} />

      <KpiGrid>
        <KpiCard label={t.kpi.revenue} value={fmt.moneyCompact(kpis.revenue)} delta={makeDelta(ctx, kpis.revenue, prev.revenue)} caption={vs} />
        <KpiCard
          label={t.kpi.deliveriesPerDay}
          value={fmt.number(deliveriesPerDay, 1)}
          delta={makeDelta(ctx, kpis.deliveries, prev.deliveries)}
          progress={
            target
              ? { ratio: deliveriesPerDay / target, label: interpolate(t.kpi.targetProgress, { pct: fmt.pct(deliveriesPerDay / target, 0), target: fmt.number(target) }) }
              : null
          }
        />
        {fin ? (
          <KpiCard
            label={t.kpi.contribution}
            value={fmt.moneyCompact(kpis.contribution)}
            delta={makeDelta(ctx, kpis.contribution, prev.contribution)}
            caption={kpis.contributionPct != null ? `${t.kpi.contributionPct} ${fmt.pct(kpis.contributionPct, 0)}` : undefined}
          />
        ) : (
          <KpiCard label={t.kpi.ordersCreated} value={fmt.compact(kpis.created)} delta={makeDelta(ctx, kpis.created, prev.created)} caption={vs} />
        )}
        <KpiCard
          label={t.kpi.deliveryRate}
          value={fmt.pct(kpis.deliveryRate)}
          hint={t.kpi.deliveryRateHint}
          delta={makeDelta(ctx, kpis.deliveryRate, prev.deliveryRate, { mode: "points" })}
          progress={targets.deliveryRate && kpis.deliveryRate != null ? { ratio: kpis.deliveryRate / targets.deliveryRate, label: `${t.kpi.target} ${fmt.pct(targets.deliveryRate, 0)}` } : null}
        />
        <KpiCard
          label={t.kpi.confirmationRate}
          value={fmt.pct(kpis.confirmationRate)}
          delta={makeDelta(ctx, kpis.confirmationRate, prev.confirmationRate, { mode: "points" })}
          progress={
            targets.confirmationRate && kpis.confirmationRate != null
              ? { ratio: kpis.confirmationRate / targets.confirmationRate, label: `${t.kpi.target} ${fmt.pct(targets.confirmationRate, 0)}` }
              : null
          }
        />
        {kpis.spend > 0 ? (
          <KpiCard label={t.kpi.roas} value={fmt.ratio(kpis.roas)} delta={makeDelta(ctx, kpis.roas, prev.roas)} caption={`${t.kpi.spend} ${fmt.moneyCompact(kpis.spend)}`} />
        ) : (
          <KpiCard label={t.kpi.aov} value={fmt.money(kpis.aov)} delta={makeDelta(ctx, kpis.aov, prev.aov)} caption={vs} />
        )}
      </KpiGrid>

      <div className="grid gap-4 xl:grid-cols-2">
        <Card title={fin ? t.overview.revenueTrend : t.overview.revenueTrendMember}>
          <TrendChart
            kind="area"
            data={points.map((p) => ({ day: p.day, revenue: p.revenue, contribution: p.contribution }))}
            series={[
              { key: "revenue", label: t.kpi.revenue, color: "var(--series-1)" },
              ...(fin ? [{ key: "contribution", label: t.kpi.contribution, color: "var(--series-3)" }] : []),
            ]}
            valueFormat="money"
            locale={ctx.locale}
            currency={ctx.org.base_currency}
            bucket={bucket}
          />
        </Card>
        <Card title={t.overview.deliveriesTrend}>
          <TrendChart
            kind="bar"
            data={points.map((p) => ({ day: p.day, deliveries: p.deliveries }))}
            series={[{ key: "deliveries", label: t.kpi.deliveries, color: "var(--series-1)" }]}
            valueFormat="number"
            locale={ctx.locale}
            currency={ctx.org.base_currency}
            bucket={bucket}
            reference={bucket === "day" && target ? { value: target, label: `${t.kpi.target} ${fmt.number(target)}` } : null}
          />
        </Card>
      </div>

      <div className="grid gap-4 xl:grid-cols-3">
        <Card title={t.overview.funnel}>
          <BarList
            items={[
              { key: "created", label: t.funnel.created, value: kpis.created, display: fmt.number(kpis.created) },
              { key: "confirmed", label: t.funnel.confirmed, value: kpis.confirmed, display: fmt.number(kpis.confirmed), detail: fmt.pct(kpis.confirmationRate, 0) },
              { key: "shipped", label: t.funnel.shipped, value: kpis.shipped, display: fmt.number(kpis.shipped), detail: fmt.pct(kpis.confirmed ? kpis.shipped / kpis.confirmed : null, 0) },
              { key: "delivered", label: t.funnel.delivered, value: kpis.delivered, display: fmt.number(kpis.delivered), detail: fmt.pct(kpis.endToEndRate, 0) },
            ]}
          />
        </Card>

        <Card title={t.overview.bottlenecks} subtitle={t.overview.bottlenecksHint}>
          {bottlenecks.length === 0 ? (
            <EmptyState>{t.overview.noBottleneck}</EmptyState>
          ) : (
            <ol className="space-y-3">
              {bottlenecks.map((b, i) => {
                const title =
                  b.kind === "unprofitable"
                    ? interpolate(t.bottleneck.unprofitable, { name: dims.marketById.get(b.marketId!)?.name ?? "—" })
                    : t.bottleneck[b.kind];
                const text =
                  b.kind === "confirmation"
                    ? interpolate(t.bottleneck.confirmationText, { rate: fmt.pct(b.current, 0), target: fmt.pct(b.target, 0), gain: fmt.number(b.impactPerDay, 1) })
                    : b.kind === "delivery"
                      ? interpolate(t.bottleneck.deliveryText, { rate: fmt.pct(b.current, 0), target: fmt.pct(b.target, 0), gain: fmt.number(b.impactPerDay, 1) })
                      : b.kind === "volume"
                        ? interpolate(t.bottleneck.volumeText, { current: fmt.number(b.current, 1), target: fmt.number(b.target), orders: fmt.number(b.extraOrdersPerDay ?? 0) })
                        : interpolate(t.bottleneck.unprofitableText, { margin: fmt.money(b.contribution ?? 0) });
                return (
                  <li key={`${b.kind}-${b.marketId ?? i}`} className="flex gap-3">
                    <span className="grid size-6 shrink-0 place-items-center rounded-full bg-surface-2 text-xs font-semibold text-ink tabular">{i + 1}</span>
                    <div>
                      <p className="text-sm font-medium text-ink">
                        {title}
                        {b.kind !== "unprofitable" && (
                          <span className="ml-2 text-xs font-normal text-ink-3">
                            +{fmt.number(b.impactPerDay, 1)} {t.bottleneck.perDay}
                          </span>
                        )}
                      </p>
                      <p className="mt-0.5 text-xs text-ink-2">{text}</p>
                    </div>
                  </li>
                );
              })}
            </ol>
          )}
        </Card>

        <Card
          title={t.overview.alerts}
          actions={
            <Link href="/dashboard/alerts" className="text-xs font-medium text-brand hover:underline">
              {t.common.viewAll}
            </Link>
          }
        >
          {alerts.length === 0 ? (
            <EmptyState>{t.overview.noAlerts}</EmptyState>
          ) : (
            <ul className="space-y-3">
              {alerts.slice(0, 5).map((a) => (
                <li key={a.rule.id} className="flex items-start justify-between gap-3">
                  <div>
                    <p className="text-sm font-medium text-ink">{a.rule.name}</p>
                    <p className="text-xs text-ink-3">{t.alerts.metrics[a.rule.metric as keyof typeof t.alerts.metrics] ?? a.rule.metric}</p>
                  </div>
                  <StatusBadge status={a.rule.severity === "critical" ? "critical" : a.rule.severity === "warning" ? "warning" : "info"} label={t.alerts.severity[a.rule.severity]} />
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>

      {!f.marketId && markets.length > 1 && (
        <Card title={t.overview.byMarket}>
          <DataTable
            rows={markets}
            rowKey={(r) => r.id}
            columns={[
              { key: "name", header: t.sales.market, cell: (r) => <span className="font-medium text-ink">{r.name}</span> },
              { key: "orders", header: t.kpi.ordersCreated, align: "right", cell: (r) => fmt.number(r.kpis.created) },
              { key: "conf", header: t.kpi.confirmationRate, align: "right", cell: (r) => fmt.pct(r.kpis.confirmationRate, 0) },
              { key: "deliv", header: t.kpi.deliveryRate, align: "right", cell: (r) => fmt.pct(r.kpis.deliveryRate, 0) },
              { key: "deliveries", header: t.kpi.deliveries, align: "right", cell: (r) => fmt.number(r.kpis.deliveries) },
              { key: "revenue", header: t.kpi.revenue, align: "right", cell: (r) => fmt.money(r.kpis.revenue) },
              ...(fin
                ? [
                    {
                      key: "contrib",
                      header: t.kpi.contribution,
                      align: "right" as const,
                      cell: (r: (typeof markets)[number]) => (
                        <span className={r.kpis.contribution < 0 ? "font-medium text-critical-text" : "text-ink"}>{fmt.money(r.kpis.contribution)}</span>
                      ),
                    },
                    { key: "pct", header: t.kpi.contributionPct, align: "right" as const, cell: (r: (typeof markets)[number]) => <Badge tone={(r.kpis.contributionPct ?? 0) < 0 ? "critical" : "neutral"}>{fmt.pct(r.kpis.contributionPct, 0)}</Badge> },
                  ]
                : []),
            ]}
          />
        </Card>
      )}
    </>
  );
}
