import type { Metadata } from "next";
import { Card, EmptyState, PageHeader, StatusBadge } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import { loadAlertRows, loadAlertRules, loadAlertSnapshot, loadDimensions } from "@ceo/backend/server/data";
import { interpolate } from "@/lib/i18n";
import { evaluateRules, maxWindow, type EvaluatedRule } from "@ceo/backend/core/kpi/alerts";

export const metadata: Metadata = { title: "Alerts" };

const OPERATORS: Record<string, string> = { lt: "<", lte: "≤", gt: ">", gte: "≥", drop_pct: "↘ %", rise_pct: "↗ %" };

export default async function AlertsPage() {
  const ctx = await getPageContext();
  const t = ctx.dict;
  const fmt = ctx.fmt;

  const [rules, snapshot, dims] = await Promise.all([loadAlertRules(ctx), loadAlertSnapshot(ctx), loadDimensions(ctx)]);
  const rows = await loadAlertRows(ctx, maxWindow(rules));
  const evaluated = evaluateRules(rules, rows, ctx.today, snapshot);

  const show = (e: EvaluatedRule, v: number | null) => {
    if (v == null) return t.alerts.noValue;
    if (e.rule.operator === "drop_pct" || e.rule.operator === "rise_pct") return `${fmt.number(v, 1)} %`;
    switch (e.unit) {
      case "pct":
        return `${fmt.number(v, 1)} %`;
      case "money":
        return fmt.money(v);
      case "ratio":
        return fmt.ratio(v);
      case "days":
        return interpolate(t.logistics.days, { n: fmt.number(v, 1) });
      default:
        return fmt.number(v, 1);
    }
  };

  const triggered = evaluated.filter((e) => e.triggered);
  const ok = evaluated.filter((e) => !e.triggered);

  const list = (items: EvaluatedRule[]) => (
    <ul className="divide-y divide-line">
      {items.map((e) => {
        const metric = t.alerts.metrics[e.rule.metric as keyof typeof t.alerts.metrics] ?? e.rule.metric;
        const market = e.rule.market_id ? dims.marketById.get(e.rule.market_id)?.name : null;
        const status = !e.triggered ? "good" : e.rule.severity === "critical" ? "critical" : e.rule.severity === "warning" ? "warning" : "info";
        return (
          <li key={e.rule.id} className="flex flex-wrap items-center justify-between gap-3 py-3">
            <div className="min-w-0">
              <p className="text-sm font-medium text-ink">{e.rule.name}</p>
              <p className="text-xs text-ink-3">
                {[metric, market, interpolate(t.alerts.window, { n: e.rule.window_days })].filter(Boolean).join(" · ")}
              </p>
            </div>
            <div className="flex items-center gap-6 text-right">
              <div>
                <p className="text-xs text-ink-3">{t.alerts.observed}</p>
                <p className="text-sm font-semibold text-ink tabular">{show(e, e.value)}</p>
              </div>
              <div>
                <p className="text-xs text-ink-3">{t.alerts.threshold}</p>
                <p className="text-sm text-ink-2 tabular">
                  {OPERATORS[e.rule.operator]} {show(e, Number(e.rule.threshold))}
                </p>
              </div>
              <div className="w-28 text-left">
                <StatusBadge status={status} label={e.triggered ? t.alerts.severity[e.rule.severity] : t.alerts.ok} />
              </div>
            </div>
          </li>
        );
      })}
    </ul>
  );

  return (
    <>
      <PageHeader title={t.alerts.title} subtitle={t.alerts.subtitle} />
      {evaluated.length === 0 ? (
        <Card>
          <EmptyState>{t.alerts.none}</EmptyState>
        </Card>
      ) : (
        <>
          {triggered.length > 0 && (
            <Card title={`${t.alerts.triggered} (${triggered.length})`} bodyClassName="py-1">
              {list(triggered)}
            </Card>
          )}
          {ok.length > 0 && (
            <Card title={`${t.alerts.ok} (${ok.length})`} bodyClassName="py-1">
              {list(ok)}
            </Card>
          )}
        </>
      )}
    </>
  );
}
