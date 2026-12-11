import type { Metadata } from "next";
import { Card, DataTable, KpiCard, KpiGrid, PageHeader, StatusBadge } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import { loadDimensions, loadInventory, readFilters, type SearchParams } from "@ceo/backend/server/data";
import { interpolate } from "@/lib/i18n";

export const metadata: Metadata = { title: "Inventory" };

export default async function InventoryPage({ searchParams }: { searchParams: SearchParams }) {
  const ctx = await getPageContext();
  const f = await readFilters(ctx, searchParams);
  const t = ctx.dict;
  const fmt = ctx.fmt;

  const [levels, dims] = await Promise.all([loadInventory(ctx), loadDimensions(ctx)]);
  const rows = levels
    .filter((l) => !f.marketId || l.market_id === f.marketId)
    .map((l) => ({
      ...l,
      key: `${l.product_id}-${l.warehouse_id}`,
      product: dims.productById.get(l.product_id),
      warehouse: dims.warehouseById.get(l.warehouse_id)?.name ?? t.common.unknown,
      status: l.is_out_of_stock ? ("critical" as const) : l.needs_reorder ? ("warning" as const) : ("good" as const),
    }))
    // Ruptures et réappros d'abord, puis couverture croissante
    .sort((a, b) => {
      const rank = { critical: 0, warning: 1, good: 2 };
      return rank[a.status] - rank[b.status] || (a.coverage_days ?? Infinity) - (b.coverage_days ?? Infinity);
    });

  const coverages = rows.filter((r) => r.coverage_days != null).map((r) => r.coverage_days as number).sort((a, b) => a - b);
  const median = coverages.length ? coverages[Math.floor(coverages.length / 2)] : null;
  const days = (n: number | null) => (n == null ? "—" : interpolate(t.logistics.days, { n: fmt.number(n, 0) }));

  return (
    <>
      <PageHeader title={t.inventory.title} subtitle={[ctx.org.name, f.marketId ? dims.marketById.get(f.marketId)?.name : null, fmt.date(ctx.today)].filter(Boolean).join(" · ")} />

      <KpiGrid>
        <KpiCard label={t.inventory.skus} value={fmt.number(rows.length)} />
        <KpiCard label={t.inventory.outOfStock} value={fmt.number(rows.filter((r) => r.status === "critical").length)} />
        <KpiCard label={t.inventory.toReorder} value={fmt.number(rows.filter((r) => r.status === "warning").length)} />
        <KpiCard label={t.inventory.medianCoverage} value={days(median)} />
        <KpiCard label={t.inventory.onHand} value={fmt.compact(rows.reduce((s, r) => s + r.on_hand, 0))} />
        <KpiCard label={t.inventory.incoming} value={fmt.compact(rows.reduce((s, r) => s + r.incoming_qty, 0))} />
      </KpiGrid>

      <Card>
        <DataTable
          rows={rows}
          rowKey={(r) => r.key}
          empty={t.common.noData}
          columns={[
            {
              key: "product",
              header: t.inventory.product,
              cell: (r) => (
                <div>
                  <p className="font-medium text-ink">{r.product?.name ?? t.common.unknown}</p>
                  <p className="font-mono text-xs text-ink-3">{r.product?.sku}</p>
                </div>
              ),
            },
            { key: "wh", header: t.inventory.warehouse, cell: (r) => r.warehouse },
            { key: "onhand", header: t.inventory.onHand, align: "right", cell: (r) => <span className="font-medium text-ink">{fmt.number(r.on_hand)}</span> },
            { key: "sold", header: t.inventory.sold30d, align: "right", cell: (r) => fmt.number(r.sold_30d) },
            { key: "cov", header: t.inventory.coverage, align: "right", cell: (r) => days(r.coverage_days) },
            { key: "incoming", header: t.inventory.incoming, align: "right", cell: (r) => (r.incoming_qty > 0 ? fmt.number(r.incoming_qty) : "—") },
            { key: "next", header: t.inventory.nextArrival, align: "right", cell: (r) => (r.next_arrival_at ? fmt.date(r.next_arrival_at) : "—") },
            {
              key: "status",
              header: t.inventory.status,
              cell: (r) => (
                <StatusBadge status={r.status} label={r.status === "critical" ? t.inventory.out : r.status === "warning" ? t.inventory.reorder : t.inventory.ok} />
              ),
            },
          ]}
        />
      </Card>
    </>
  );
}
