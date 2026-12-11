import "server-only";
import type { AppContext } from "./context";

export interface IntegrationRow {
  id: string;
  name: string;
  provider: string;
  status: string;
  last_synced_at: string | null;
  last_error: string | null;
  webhook_secret: string;
}

export interface SyncRunRow {
  id: string;
  integration_id: string;
  trigger_type: string;
  status: string;
  started_at: string;
  records_received: number;
  records_upserted: number;
  records_failed: number;
  error: string | null;
}

export interface StatusMappingRow {
  id: string;
  integration_id: string;
  source_status: string;
  order_status: string | null;
  payment_status: string | null;
  counts_as_contact_attempt: boolean;
}

/** Sources de données de l'entreprise, 10 dernières synchronisations et correspondances de statuts. */
export async function loadIntegrationsOverview(ctx: AppContext) {
  const [integrations, runs, mappings] = await Promise.all([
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
  ]);
  return {
    integrations: (integrations.data ?? []) as IntegrationRow[],
    runs: (runs.data ?? []) as SyncRunRow[],
    mappings: (mappings.data ?? []) as StatusMappingRow[],
  };
}
