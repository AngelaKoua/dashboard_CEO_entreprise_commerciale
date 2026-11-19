import type { Metadata } from "next";
import { headers } from "next/headers";
import { Badge, Card, DataTable, Forbidden, PageHeader, StatusBadge } from "@/components/ui";
import { getAppContext } from "@/lib/context";
import { loadDimensions } from "@/lib/data";
import { deleteStatusMapping } from "@/lib/integrations/actions";
import { CsvImporter } from "./csv-importer";
import { MappingForm, NewSourceForm, SecretField } from "./forms";

export const metadata: Metadata = { title: "Integrations" };

interface IntegrationRow {
  id: string;
  name: string;
  provider: string;
  status: string;
  last_synced_at: string | null;
  last_error: string | null;
  webhook_secret: string;
}

export default async function IntegrationsPage() {
  const ctx = await getAppContext();
  const t = ctx.dict;
  const ti = t.integrations;
  // Les intégrations font partie des données sensibles (owner / admin / analyst)
  if (!ctx.canSeeFinancials) return <Forbidden title={t.errors.forbidden} text={t.errors.forbiddenText} />;
  const fmt = ctx.fmt;

  const [integrationsRes, runsRes, mappingsRes, dims] = await Promise.all([
    ctx.supabase
      .from("integrations")
      .select("id, name, provider, status, last_synced_at, last_error, webhook_secret")
      .eq("organization_id", ctx.org.id)
      .order("created_at"),
    ctx.supabase
      .from("sync_runs")
      .select("id, integration_id, trigger_type, status, started_at, records_received, records_upserted, records_failed, error")
      .eq("organization_id", ctx.org.id)
      .order("started_at", { ascending: false })
      .limit(10),
    ctx.supabase
      .from("status_mappings")
      .select("id, integration_id, source_status, order_status, payment_status, counts_as_contact_attempt")
      .eq("organization_id", ctx.org.id)
      .order("source_status"),
    loadDimensions(ctx),
  ]);
  const integrations = (integrationsRes.data ?? []) as IntegrationRow[];
  const runs = runsRes.data ?? [];
  const mappings = mappingsRes.data ?? [];
  const nameOf = new Map(integrations.map((i) => [i.id, i.name]));

  const h = await headers();
  const origin = `${h.get("x-forwarded-proto") ?? "http"}://${h.get("host") ?? "localhost:3000"}`;
  const webhookSources = integrations.filter((i) => i.provider !== "csv_import");
  const statusTone = (s: string) => (s === "active" ? "good" : s === "error" ? "critical" : s === "paused" ? "warning" : "info");

  return (
    <>
      <PageHeader title={ti.title} subtitle={ti.subtitle} />

      <Card title={ti.sources} actions={ctx.isAdmin ? undefined : <Badge>{t.common.readOnly}</Badge>}>
        <DataTable
          rows={integrations}
          rowKey={(r) => r.id}
          empty={t.common.noData}
          columns={[
            { key: "name", header: ti.name, cell: (r) => <span className="font-medium text-ink">{r.name}</span> },
            { key: "provider", header: ti.provider, cell: (r) => <Badge>{ti.providers[r.provider as keyof typeof ti.providers] ?? r.provider}</Badge> },
            {
              key: "status",
              header: ti.status,
              cell: (r) => <StatusBadge status={statusTone(r.status)} label={ti.statuses[r.status as keyof typeof ti.statuses] ?? r.status} />,
            },
            { key: "sync", header: ti.lastSync, align: "right", cell: (r) => (r.last_synced_at ? fmt.dateTime(r.last_synced_at) : ti.never) },
          ]}
        />
        {ctx.isAdmin && (
          <div className="mt-5 border-t border-line pt-4">
            <p className="mb-2 text-xs font-semibold tracking-wide text-ink-3 uppercase">{ti.newSource}</p>
            <NewSourceForm t={ti} />
          </div>
        )}
      </Card>

      {ctx.isAdmin ? (
        <Card title={ti.importTitle}>
          <CsvImporter
            t={ti}
            sources={integrations.filter((i) => i.provider === "csv_import").map((i) => ({ id: i.id, name: i.name }))}
            markets={dims.markets.map((m) => ({ id: m.id, name: m.name }))}
          />
        </Card>
      ) : null}

      {ctx.isAdmin && webhookSources.length > 0 && (
        <Card title={ti.webhook} subtitle={ti.webhookHelp}>
          <ul className="divide-y divide-line">
            {webhookSources.map((i) => (
              <li key={i.id} className="space-y-1 py-3 text-sm">
                <p className="font-medium text-ink">{i.name}</p>
                <p className="text-xs text-ink-2">
                  {ti.endpoint} : <code className="rounded bg-surface-2 px-1.5 py-0.5 font-mono text-ink">{`${origin}/api/integrations/${i.id}/webhook`}</code>
                </p>
                <p className="text-xs text-ink-2">
                  {ti.secret} : <SecretField value={i.webhook_secret} label={ti.show} />
                </p>
              </li>
            ))}
          </ul>
          <pre className="mt-3 overflow-x-auto rounded-lg bg-surface-2 p-3 text-xs text-ink-2">{`curl -X POST ${origin}/api/integrations/<id>/webhook \\
  -H "content-type: application/json" -H "x-webhook-secret: <secret>" \\
  -d '{"orders":[{"external_id":"A-1001","ordered_at":"2026-11-19T10:00:00Z","status":"Livrée","total_amount":49.9,"currency":"${ctx.org.base_currency}","market":"${dims.markets[0]?.code ?? "FR"}"}]}'`}</pre>
        </Card>
      )}

      <Card title={ti.mappings} subtitle={ti.mappingsHelp}>
        <DataTable
          rows={mappings}
          rowKey={(r) => r.id}
          empty={t.common.noData}
          columns={[
            { key: "source", header: ti.target, cell: (r) => nameOf.get(r.integration_id) ?? "—" },
            { key: "status", header: ti.sourceStatus, cell: (r) => <code className="font-mono text-xs text-ink">{r.source_status}</code> },
            { key: "order", header: ti.orderStatus, cell: (r) => (r.order_status ? t.sales.statuses[r.order_status as keyof typeof t.sales.statuses] : ti.none) },
            { key: "payment", header: ti.paymentStatus, cell: (r) => (r.payment_status ? t.sales.paymentStatuses[r.payment_status as keyof typeof t.sales.paymentStatuses] : ti.none) },
            { key: "contact", header: ti.contactAttempt, cell: (r) => (r.counts_as_contact_attempt ? "✓" : "") },
            ...(ctx.isAdmin
              ? [
                  {
                    key: "rm",
                    header: "",
                    align: "right" as const,
                    cell: (r: (typeof mappings)[number]) => (
                      <form action={deleteStatusMapping}>
                        <input type="hidden" name="id" value={r.id} />
                        <button className="text-xs text-ink-3 hover:text-critical-text">{ti.remove}</button>
                      </form>
                    ),
                  },
                ]
              : []),
          ]}
        />
        {ctx.isAdmin && integrations.length > 0 && (
          <div className="mt-4 border-t border-line pt-4">
            <MappingForm
              t={ti}
              integrations={integrations.map((i) => ({ id: i.id, name: i.name }))}
              statuses={t.sales.statuses}
              payments={t.sales.paymentStatuses}
            />
          </div>
        )}
      </Card>

      <Card title={ti.history}>
        <DataTable
          rows={runs}
          rowKey={(r) => r.id}
          empty={t.common.noData}
          columns={[
            { key: "when", header: ti.started, cell: (r) => fmt.dateTime(r.started_at) },
            { key: "source", header: ti.target, cell: (r) => nameOf.get(r.integration_id) ?? "—" },
            { key: "trigger", header: "", cell: (r) => <Badge>{r.trigger_type}</Badge> },
            {
              key: "status",
              header: ti.status,
              cell: (r) => (
                <StatusBadge
                  status={r.status === "succeeded" ? "good" : r.status === "failed" ? "critical" : r.status === "partial" ? "warning" : "info"}
                  label={ti.runStatuses[r.status as keyof typeof ti.runStatuses] ?? r.status}
                />
              ),
            },
            { key: "received", header: ti.received, align: "right", cell: (r) => fmt.number(r.records_received) },
            { key: "upserted", header: ti.upserted, align: "right", cell: (r) => fmt.number(r.records_upserted) },
            { key: "failed", header: ti.failed, align: "right", cell: (r) => fmt.number(r.records_failed) },
          ]}
        />
      </Card>
    </>
  );
}
