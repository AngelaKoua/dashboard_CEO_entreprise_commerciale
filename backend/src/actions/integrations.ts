"use server";

import { revalidatePath } from "next/cache";
import { getAppContext } from "../server/context";
import { ingestOrders, loadStatusMappings, type IngestSummary } from "../server/ingest";
import { IMPORT_BATCH_SIZE, normalizeRecord, ORDER_FIELDS, type OrderField } from "../core/integrations/normalize";

const PROVIDERS = ["csv_import", "webhook", "shopify", "woocommerce", "stripe", "meta_ads", "google_ads", "tiktok_ads", "carrier_api", "custom"];
const ORDER_STATUSES = ["pending", "confirmed", "shipped", "delivered", "returned", "cancelled"];
const PAYMENT_STATUSES = ["unpaid", "partially_paid", "paid", "refunded"];

export interface ImportBatch {
  integrationId: string;
  defaultMarketId: string | null;
  dayFirst: boolean;
  /** Lignes déjà réduites aux champs mappés ; normalisées à nouveau côté serveur. */
  rows: { line: number; values: Partial<Record<OrderField, string>> }[];
}

export type ImportResult = { ok: true; summary: IngestSummary } | { ok: false; error: string };

export async function importOrdersBatch(batch: ImportBatch): Promise<ImportResult> {
  const ctx = await getAppContext();
  if (!ctx.isAdmin) return { ok: false, error: "forbidden" };
  if (!Array.isArray(batch.rows) || batch.rows.length > IMPORT_BATCH_SIZE) return { ok: false, error: "batch_too_large" };

  // L'intégration doit appartenir à l'organisation active (RLS + contrôle explicite)
  const { data: integration } = await ctx.supabase
    .from("integrations")
    .select("id")
    .eq("id", batch.integrationId)
    .eq("organization_id", ctx.org.id)
    .maybeSingle();
  if (!integration) return { ok: false, error: "unknown_integration" };

  const mappings = await loadStatusMappings(ctx.supabase, integration.id);
  const valid: Parameters<typeof ingestOrders>[0]["orders"] = [];
  const errors: IngestSummary["errors"] = [];
  for (const row of batch.rows) {
    const values = Object.fromEntries(
      ORDER_FIELDS.map((f) => [f, typeof row.values?.[f] === "string" ? row.values[f]!.slice(0, 500) : null]),
    ) as Record<OrderField, string | null>;
    const res = normalizeRecord((f) => values[f], { mappings, dayFirst: batch.dayFirst });
    if (res.ok) valid.push({ line: row.line, order: res.order, raw: values });
    else errors.push({ line: row.line, error: res.error });
  }

  try {
    const summary = await ingestOrders({
      supabase: ctx.supabase,
      organizationId: ctx.org.id,
      baseCurrency: ctx.org.base_currency,
      integrationId: integration.id,
      orders: valid,
      defaultMarketId: batch.defaultMarketId,
      trigger: "upload",
    });
    summary.received += errors.length;
    summary.failed += errors.length;
    summary.errors = [...errors, ...summary.errors].slice(0, 20);
    revalidatePath("/dashboard", "layout");
    return { ok: true, summary };
  } catch (e) {
    return { ok: false, error: e instanceof Error ? e.message : String(e) };
  }
}

export interface FormState {
  error?: string;
  ok?: boolean;
}

export async function createIntegration(_: FormState, formData: FormData): Promise<FormState> {
  const ctx = await getAppContext();
  if (!ctx.isAdmin) return { error: "forbidden" };
  const name = String(formData.get("name") ?? "").trim().slice(0, 80);
  const provider = String(formData.get("provider") ?? "csv_import");
  if (!name || !PROVIDERS.includes(provider)) return { error: "invalid" };
  const { error } = await ctx.supabase.from("integrations").insert({ organization_id: ctx.org.id, name, provider });
  if (error) return { error: error.message };
  revalidatePath("/dashboard/integrations");
  return { ok: true };
}

export async function addStatusMapping(_: FormState, formData: FormData): Promise<FormState> {
  const ctx = await getAppContext();
  if (!ctx.isAdmin) return { error: "forbidden" };
  const integrationId = String(formData.get("integration_id") ?? "");
  const source = String(formData.get("source_status") ?? "").trim().slice(0, 120);
  const orderStatus = String(formData.get("order_status") ?? "");
  const paymentStatus = String(formData.get("payment_status") ?? "");
  const contact = formData.get("counts_as_contact_attempt") === "on";
  if (!source) return { error: "invalid" };
  const { data: owned } = await ctx.supabase
    .from("integrations")
    .select("id")
    .eq("id", integrationId)
    .eq("organization_id", ctx.org.id)
    .maybeSingle();
  if (!owned) return { error: "unknown_integration" };
  const { error } = await ctx.supabase.from("status_mappings").upsert(
    {
      organization_id: ctx.org.id,
      integration_id: integrationId,
      source_status: source,
      order_status: ORDER_STATUSES.includes(orderStatus) ? orderStatus : null,
      payment_status: PAYMENT_STATUSES.includes(paymentStatus) ? paymentStatus : null,
      counts_as_contact_attempt: contact,
    },
    { onConflict: "integration_id,source_status" },
  );
  if (error) return { error: error.message };
  revalidatePath("/dashboard/integrations");
  return { ok: true };
}

export async function deleteStatusMapping(formData: FormData) {
  const ctx = await getAppContext();
  if (!ctx.isAdmin) return;
  await ctx.supabase.from("status_mappings").delete().eq("id", String(formData.get("id") ?? "")).eq("organization_id", ctx.org.id);
  revalidatePath("/dashboard/integrations");
}
