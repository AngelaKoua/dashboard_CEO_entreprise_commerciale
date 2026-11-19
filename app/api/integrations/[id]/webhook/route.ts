import { timingSafeEqual } from "node:crypto";
import { NextResponse, type NextRequest } from "next/server";
import { ingestOrders, loadStatusMappings } from "@/lib/integrations/ingest";
import { normalizeObject } from "@/lib/integrations/normalize";
import { createAdminClient } from "@/lib/supabase/server";

const MAX_ORDERS = 500;

function safeEqual(a: string, b: string) {
  const ab = Buffer.from(a);
  const bb = Buffer.from(b);
  return ab.length === bb.length && timingSafeEqual(ab, bb);
}

/**
 * Réception de commandes poussées par une source externe (boutique, transporteur, ERP…).
 *   POST /api/integrations/<id>/webhook
 *   En-tête : x-webhook-secret: <secret affiché dans Intégrations>
 *   Corps   : { "orders": [ { "external_id": "...", "ordered_at": "...", "status": "...", "total_amount": 49.9, ... } ] }
 *             (ou une commande seule). Les noms de champs usuels FR/EN sont reconnus.
 */
export async function POST(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const secret = request.headers.get("x-webhook-secret") ?? "";
  if (!/^[0-9a-f-]{36}$/i.test(id) || !secret) return NextResponse.json({ error: "unauthorized" }, { status: 401 });

  const admin = createAdminClient();
  if (!admin) return NextResponse.json({ error: "webhooks_not_configured" }, { status: 503 });

  const { data: integration } = await admin
    .from("integrations")
    .select("id, organization_id, webhook_secret, status, organization:organizations(base_currency)")
    .eq("id", id)
    .maybeSingle();
  // Même réponse que l'intégration existe ou non : ne révèle pas les identifiants valides
  if (!integration || !safeEqual(integration.webhook_secret, secret)) {
    return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  }
  if (integration.status === "paused" || integration.status === "disconnected") {
    return NextResponse.json({ error: "integration_paused" }, { status: 409 });
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "invalid_json" }, { status: 400 });
  }
  const list = Array.isArray((body as { orders?: unknown })?.orders) ? (body as { orders: unknown[] }).orders : [body];
  if (list.length === 0 || list.length > MAX_ORDERS) {
    return NextResponse.json({ error: `expected 1 to ${MAX_ORDERS} orders` }, { status: 400 });
  }

  const mappings = await loadStatusMappings(admin, integration.id);
  const valid: Parameters<typeof ingestOrders>[0]["orders"] = [];
  const errors: { line: number; error: string }[] = [];
  list.forEach((item, i) => {
    if (!item || typeof item !== "object" || Array.isArray(item)) return errors.push({ line: i + 1, error: "not_an_object" });
    const res = normalizeObject(item as Record<string, unknown>, { mappings, dayFirst: false });
    if (res.ok) valid.push({ line: i + 1, order: res.order, raw: item as Record<string, unknown> });
    else errors.push({ line: i + 1, error: res.error });
  });

  try {
    const org = integration.organization as unknown as { base_currency: string } | null;
    const summary = await ingestOrders({
      supabase: admin,
      organizationId: integration.organization_id,
      baseCurrency: org?.base_currency ?? "EUR",
      integrationId: integration.id,
      orders: valid,
      trigger: "webhook",
    });
    return NextResponse.json({
      received: list.length,
      inserted: summary.inserted,
      updated: summary.updated,
      failed: summary.failed + errors.length,
      errors: [...errors, ...summary.errors].slice(0, 20),
    });
  } catch (e) {
    return NextResponse.json({ error: e instanceof Error ? e.message : "ingest_failed" }, { status: 500 });
  }
}
