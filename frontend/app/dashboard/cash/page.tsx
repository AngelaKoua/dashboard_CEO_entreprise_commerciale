import type { Metadata } from "next";
import { TrendChart } from "@/components/charts";
import { BarList, Card, DataTable, Forbidden, KpiCard, KpiGrid, PageHeader } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import { loadCashBalances, loadCashHistory, loadExpenses, loadReceivablesAging, readFilters, type SearchParams } from "@ceo/backend/server/data";
import { periodCaption } from "@/lib/view";

export const metadata: Metadata = { title: "Cash" };

const BUCKETS = ["not_due", "0_30", "31_60", "61_90", "90_plus"] as const;

export default async function CashPage({ searchParams }: { searchParams: SearchParams }) {
  const ctx = await getPageContext();
  const t = ctx.dict;
  if (!ctx.canSeeFinancials) return <Forbidden title={t.errors.forbidden} text={t.errors.forbiddenText} />;

  const f = await readFilters(ctx, searchParams);
  const fmt = ctx.fmt;
  const [balances, aging, history, expenses] = await Promise.all([
    loadCashBalances(ctx),
    loadReceivablesAging(ctx),
    loadCashHistory(ctx, f.period),
    loadExpenses(ctx, f.period),
  ]);

  const available = balances.filter((b) => b.type !== "carrier_wallet").reduce((s, b) => s + (b.balance_base ?? 0), 0);
  const inTransit = balances.filter((b) => b.type === "carrier_wallet").reduce((s, b) => s + (b.balance_base ?? 0), 0);
  const receivables = aging.reduce((s, a) => s + a.amount_base, 0);
  const overdue = aging.filter((a) => a.bucket !== "not_due").reduce((s, a) => s + a.amount_base, 0);
  const totalExpenses = expenses.reduce((s, e) => s + e.amount_base, 0);
  const hasTransit = balances.some((b) => b.type === "carrier_wallet");

  const sortedBalances = [...balances].sort((a, b) => (b.balance_base ?? 0) - (a.balance_base ?? 0));

  return (
    <>
      <PageHeader title={t.cash.title} subtitle={periodCaption(ctx, f)} />

      <KpiGrid>
        <KpiCard label={t.cash.available} value={fmt.moneyCompact(available)} />
        {hasTransit && <KpiCard label={t.cash.inTransit} value={fmt.moneyCompact(inTransit)} />}
        <KpiCard label={t.cash.receivables} value={fmt.moneyCompact(receivables)} />
        <KpiCard label={t.cash.overdue} value={fmt.moneyCompact(overdue)} caption={receivables > 0 ? fmt.pct(overdue / receivables, 0) : undefined} />
        <KpiCard label={t.cash.expenses} value={fmt.moneyCompact(totalExpenses)} />
      </KpiGrid>

      <Card title={t.cash.history}>
        <TrendChart
          kind="line"
          data={history.map((h) => ({ day: h.day, available: h.available, inTransit: h.inTransit }))}
          series={[
            { key: "available", label: t.cash.available, color: "var(--series-1)" },
            ...(hasTransit ? [{ key: "inTransit", label: t.cash.inTransit, color: "var(--series-2)" }] : []),
          ]}
          valueFormat="money"
          locale={ctx.locale}
          currency={ctx.org.base_currency}
        />
      </Card>

      <div className="grid gap-4 xl:grid-cols-3">
        <Card title={t.cash.accounts} className="xl:col-span-2">
          <DataTable
            rows={sortedBalances}
            rowKey={(r) => r.account_id}
            empty={t.common.noData}
            columns={[
              { key: "name", header: t.cash.account, cell: (r) => <span className="font-medium text-ink">{r.name}</span> },
              { key: "type", header: t.cash.type, cell: (r) => t.cash.accountTypes[r.type as keyof typeof t.cash.accountTypes] ?? r.type },
              {
                key: "balance",
                header: t.cash.balance,
                align: "right",
                cell: (r) =>
                  new Intl.NumberFormat(ctx.locale === "fr" ? "fr-FR" : "en-US", { style: "currency", currency: r.currency_code, maximumFractionDigits: 0 }).format(r.balance),
              },
              { key: "base", header: ctx.org.base_currency, align: "right", cell: (r) => fmt.money(r.balance_base) },
              { key: "last", header: t.cash.lastRemittance, align: "right", cell: (r) => (r.last_remittance_at ? fmt.date(r.last_remittance_at) : "—") },
            ]}
          />
        </Card>
        <div className="space-y-4">
          {receivables > 0 && (
            <Card title={t.cash.aging}>
              <BarList
                colorVar="var(--series-7)"
                items={BUCKETS.map((b) => aging.find((a) => a.bucket === b))
                  .filter((a): a is NonNullable<typeof a> => Boolean(a))
                  .map((a) => ({ key: a.bucket, label: t.cash.buckets[a.bucket as keyof typeof t.cash.buckets], value: a.amount_base, display: fmt.moneyCompact(a.amount_base), detail: `${a.orders}` }))}
              />
            </Card>
          )}
          <Card title={t.cash.expenses}>
            <BarList
              colorVar="var(--series-2)"
              items={expenses.map((e) => ({
                key: e.category,
                label: t.cash.categories[e.category as keyof typeof t.cash.categories] ?? e.category,
                value: e.amount_base,
                display: fmt.moneyCompact(e.amount_base),
              }))}
            />
          </Card>
        </div>
      </div>
    </>
  );
}
