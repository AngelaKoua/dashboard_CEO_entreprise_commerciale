import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { NormalizedOrder, StatusMapping } from "../core/integrations/normalize";

// =============================================================================
// Ingestion des commandes normalisées dans le modèle de données.
//   raw_records (trace brute, idempotente) → référentiels (marché, canal, client,
//   produit : retrouvés ou créés) → orders (insertion ou mise à jour par
//   external_id) → order_items (nouvelles commandes uniquement).
// Utilisé par l'import CSV (client de l'utilisateur, RLS appliquée) et par le
// webhook (client service_role, après vérification du secret de l'intégration).
// =============================================================================

export interface IngestSummary {
  received: number;
  inserted: number;
  updated: number;
  failed: number;
  missingFx: number;
  errors: { line: number; error: string }[];
}

export interface IngestInput {
  supabase: SupabaseClient;
  organizationId: string;
  baseCurrency: string;
  integrationId: string;
  orders: { line: number; order: NormalizedOrder; raw: Record<string, unknown> }[];
  defaultMarketId?: string | null;
  defaultChannelId?: string | null;
  trigger: "upload" | "webhook" | "manual";
}

const CHUNK = 400;
const chunks = <T,>(arr: T[], size = CHUNK) => Array.from({ length: Math.ceil(arr.length / size) }, (_, i) => arr.slice(i * size, i * size + size));
const key = (s: string) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().trim();

function fail(msg: string, err: { message: string } | null): never {
  throw new Error(`${msg}: ${err?.message ?? "unknown error"}`);
}

export async function loadStatusMappings(supabase: SupabaseClient, integrationId: string): Promise<StatusMapping[]> {
  const { data, error } = await supabase
    .from("status_mappings")
    .select("source_status, order_status, payment_status, counts_as_contact_attempt")
    .eq("integration_id", integrationId);
  if (error) fail("status_mappings", error);
  return (data ?? []) as StatusMapping[];
}

/** Dates réalistes pour un historique importé : les jalons manquants prennent la date connue la plus proche. */
function milestones(o: NormalizedOrder) {
  const at = o.ordered_at;
  const done = o.delivered_at ?? at;
  const s = o.status;
  return {
    confirmed_at: s === "pending" || (s === "cancelled" && !o.delivered_at) ? null : at,
    shipped_at: s === "shipped" || s === "delivered" || s === "returned" ? at : null,
    delivered_at: s === "delivered" ? done : null,
    returned_at: s === "returned" ? done : null,
    cancelled_at: s === "cancelled" ? at : null,
    paid_at: o.payment_status === "paid" || o.payment_status === "refunded" ? done : null,
  };
}

export async function ingestOrders(input: IngestInput): Promise<IngestSummary> {
  const { supabase, organizationId: org, integrationId } = input;
  const summary: IngestSummary = { received: input.orders.length, inserted: 0, updated: 0, failed: 0, missingFx: 0, errors: [] };
  if (input.orders.length === 0) return summary;

  // Dédoublonnage dans le lot : la dernière occurrence d'un external_id l'emporte
  const byId = new Map<string, IngestInput["orders"][number]>();
  for (const o of input.orders) byId.set(o.order.external_id, o);
  const rows = [...byId.values()];

  const { data: run, error: runError } = await supabase
    .from("sync_runs")
    .insert({ organization_id: org, integration_id: integrationId, trigger_type: input.trigger, records_received: input.orders.length })
    .select("id")
    .single();
  if (runError) fail("sync_runs", runError);

  try {
    // 1. Trace brute (idempotente par external_id)
    for (const part of chunks(rows)) {
      const { error } = await supabase.from("raw_records").upsert(
        part.map((r) => ({
          organization_id: org,
          integration_id: integrationId,
          sync_run_id: run.id,
          entity_type: "order",
          external_id: r.order.external_id,
          payload: r.raw,
          processed_at: new Date().toISOString(),
        })),
        { onConflict: "integration_id,entity_type,external_id" },
      );
      if (error) fail("raw_records", error);
    }

    // 2. Référentiels existants
    const [marketsRes, channelsRes, productsRes] = await Promise.all([
      supabase.from("markets").select("id, code, name, currency_code").eq("organization_id", org),
      supabase.from("channels").select("id, name").eq("organization_id", org),
      supabase.from("products").select("id, sku, name").eq("organization_id", org),
    ]);
    if (marketsRes.error) fail("markets", marketsRes.error);
    if (channelsRes.error) fail("channels", channelsRes.error);
    if (productsRes.error) fail("products", productsRes.error);

    const markets = new Map<string, { id: string; currency_code: string }>();
    for (const m of marketsRes.data ?? []) {
      markets.set(key(m.code), m);
      markets.set(key(m.name), m);
    }
    const channels = new Map<string, string>((channelsRes.data ?? []).map((c) => [key(c.name), c.id]));
    const products = new Map<string, string>();
    for (const p of productsRes.data ?? []) {
      products.set(`sku:${key(p.sku)}`, p.id);
      products.set(`name:${key(p.name)}`, p.id);
    }

    // 3. Création des marchés, canaux et produits inconnus
    const newMarkets = new Map<string, { code: string; name: string; currency_code: string }>();
    const newChannels = new Map<string, string>();
    const newProducts = new Map<string, { sku: string; name: string }>();
    for (const { order: o } of rows) {
      if (o.market && !markets.has(key(o.market)) && !newMarkets.has(key(o.market))) {
        const code = o.market.normalize("NFD").replace(/[^A-Za-z0-9_-]/g, "").slice(0, 32).toUpperCase() || "MKT";
        newMarkets.set(key(o.market), { code, name: o.market, currency_code: o.currency ?? input.baseCurrency });
      }
      if (o.channel && !channels.has(key(o.channel))) newChannels.set(key(o.channel), o.channel);
      if (o.item) {
        const found = (o.item.sku && products.get(`sku:${key(o.item.sku)}`)) || (o.item.name && products.get(`name:${key(o.item.name)}`));
        if (!found) {
          const sku = (o.item.sku ?? o.item.name ?? "ITEM").slice(0, 64);
          newProducts.set(`sku:${key(sku)}`, { sku, name: o.item.name ?? sku });
        }
      }
    }
    if (newMarkets.size) {
      // Évite les collisions de code avec un marché existant
      const usedCodes = new Set((marketsRes.data ?? []).map((m) => m.code.toUpperCase()));
      const payload = [...newMarkets.values()].map((m) => {
        let code = m.code;
        for (let i = 2; usedCodes.has(code); i++) code = `${m.code.slice(0, 28)}-${i}`;
        usedCodes.add(code);
        return { organization_id: org, code, name: m.name, currency_code: m.currency_code };
      });
      const { data, error } = await supabase.from("markets").insert(payload).select("id, code, name, currency_code");
      if (error) fail("markets insert", error);
      for (const m of data ?? []) markets.set(key(m.name), m);
    }
    if (newChannels.size) {
      const { data, error } = await supabase
        .from("channels")
        .insert([...newChannels.values()].map((name) => ({ organization_id: org, name, type: "other" })))
        .select("id, name");
      if (error) fail("channels insert", error);
      for (const c of data ?? []) channels.set(key(c.name), c.id);
    }
    if (newProducts.size) {
      const { data, error } = await supabase
        .from("products")
        .upsert([...newProducts.values()].map((p) => ({ organization_id: org, sku: p.sku, name: p.name })), { onConflict: "organization_id,sku" })
        .select("id, sku, name");
      if (error) fail("products insert", error);
      for (const p of data ?? []) {
        products.set(`sku:${key(p.sku)}`, p.id);
        products.set(`name:${key(p.name)}`, p.id);
      }
    }

    // 4. Clients (clé : téléphone, sinon nom)
    const customerKeys = new Map<string, { name: string; phone: string | null; city: string | null; market_id: string | null }>();
    for (const { order: o } of rows) {
      if (!o.customer) continue;
      const ext = `import:${key(o.customer.phone ?? o.customer.name ?? "")}`;
      if (ext === "import:") continue;
      customerKeys.set(ext, {
        name: o.customer.name ?? o.customer.phone ?? "—",
        phone: o.customer.phone,
        city: o.customer.city,
        market_id: (o.market && markets.get(key(o.market))?.id) || input.defaultMarketId || null,
      });
    }
    const customerIds = new Map<string, string>();
    for (const part of chunks([...customerKeys.entries()])) {
      const { data, error } = await supabase
        .from("customers")
        .upsert(part.map(([external_id, c]) => ({ organization_id: org, external_id, ...c })), { onConflict: "organization_id,external_id" })
        .select("id, external_id");
      if (error) fail("customers", error);
      for (const c of data ?? []) customerIds.set(c.external_id, c.id);
    }

    // 5. Commandes existantes (par external_id pour cette source, et numéros déjà pris)
    const existing = new Map<string, { id: string; order_number: string }>();
    const takenNumbers = new Set<string>();
    for (const part of chunks(rows.map((r) => r.order.external_id), 200)) {
      const [bySource, byNumber] = await Promise.all([
        supabase.from("orders").select("id, external_id, order_number").eq("organization_id", org).eq("integration_id", integrationId).in("external_id", part),
        supabase.from("orders").select("order_number").eq("organization_id", org).in("order_number", part),
      ]);
      if (bySource.error) fail("orders lookup", bySource.error);
      if (byNumber.error) fail("orders lookup", byNumber.error);
      for (const o of bySource.data ?? []) existing.set(o.external_id, { id: o.id, order_number: o.order_number });
      for (const o of byNumber.data ?? []) takenNumbers.add(o.order_number);
    }

    const build = (o: NormalizedOrder) => {
      const market = (o.market && markets.get(key(o.market))) || null;
      const marketId = market?.id ?? input.defaultMarketId ?? null;
      const currency = o.currency ?? market?.currency_code ?? input.baseCurrency;
      const customerKey = o.customer ? `import:${key(o.customer.phone ?? o.customer.name ?? "")}` : null;
      return {
        market_id: marketId,
        channel_id: (o.channel && channels.get(key(o.channel))) || input.defaultChannelId || null,
        customer_id: customerKey ? (customerIds.get(customerKey) ?? null) : null,
        status: o.status,
        payment_status: o.payment_status,
        currency_code: currency,
        subtotal: Math.max(0, (o.total_amount ?? 0) - o.shipping_fee),
        shipping_fee: o.shipping_fee,
        total_amount: o.total_amount ?? 0,
        ordered_at: o.ordered_at,
        ...milestones(o),
        metadata: o.source_status ? { source_status: o.source_status } : {},
      };
    };

    // 6. Mises à jour (par lots : upsert sur la clé primaire)
    for (const part of chunks(rows.filter((r) => existing.has(r.order.external_id)))) {
      const payload = part.map(({ order: o }) => {
        const current = existing.get(o.external_id)!;
        return {
          id: current.id,
          organization_id: org,
          integration_id: integrationId,
          external_id: o.external_id,
          order_number: current.order_number,
          ...build(o),
          // Recalculé par trigger (la devise ou la date ont pu changer)
          fx_to_base: null,
        };
      });
      const { error } = await supabase.from("orders").upsert(payload, { onConflict: "id" });
      if (error) {
        summary.failed += part.length;
        if (summary.errors.length < 20) summary.errors.push({ line: part[0].line, error: error.message });
      } else summary.updated += part.length;
    }

    // 7. Insertions (+ une ligne d'article si un produit est fourni)
    const toInsert = rows.filter((r) => !existing.has(r.order.external_id));
    for (const part of chunks(toInsert)) {
      const payload = part.map(({ order: o }) => ({
        organization_id: org,
        integration_id: integrationId,
        external_id: o.external_id,
        order_number: takenNumbers.has(o.external_id) ? `${o.external_id}-${integrationId.slice(0, 4)}` : o.external_id,
        contact_attempts: o.contact_attempt ? 1 : 0,
        ...build(o),
      }));
      const { data, error } = await supabase.from("orders").insert(payload).select("id, external_id, fx_to_base");
      if (error) {
        summary.failed += part.length;
        if (summary.errors.length < 20) summary.errors.push({ line: part[0].line, error: error.message });
        continue;
      }
      summary.inserted += data.length;
      summary.missingFx += data.filter((d) => d.fx_to_base == null).length;

      const idByExt = new Map(data.map((d) => [d.external_id as string, d.id as string]));
      const items = part
        .filter(({ order: o }) => o.item)
        .map(({ order: o }) => {
          const item = o.item!;
          const productId =
            (item.sku && products.get(`sku:${key(item.sku)}`)) || (item.name && products.get(`name:${key(item.name)}`)) || null;
          const unit = item.unit_price ?? (o.total_amount != null ? Math.max(0, o.total_amount - o.shipping_fee) / item.quantity : 0);
          return {
            organization_id: org,
            order_id: idByExt.get(o.external_id)!,
            product_id: productId,
            description: item.name ?? item.sku,
            quantity: item.quantity,
            unit_price: Math.round(unit * 10000) / 10000,
          };
        })
        .filter((i) => i.order_id);
      if (items.length) {
        const { error: itemsError } = await supabase.from("order_items").insert(items);
        if (itemsError && summary.errors.length < 20) summary.errors.push({ line: part[0].line, error: `items: ${itemsError.message}` });
      }
    }

    await supabase
      .from("sync_runs")
      .update({
        status: summary.failed === 0 ? "succeeded" : summary.inserted + summary.updated > 0 ? "partial" : "failed",
        finished_at: new Date().toISOString(),
        records_upserted: summary.inserted + summary.updated,
        records_failed: summary.failed,
        error: summary.errors[0]?.error ?? null,
      })
      .eq("id", run.id);
    await supabase
      .from("integrations")
      .update({ last_synced_at: new Date().toISOString(), status: "active", last_error: summary.errors[0]?.error ?? null })
      .eq("id", integrationId);
    return summary;
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    await supabase.from("sync_runs").update({ status: "failed", finished_at: new Date().toISOString(), error: message }).eq("id", run.id);
    await supabase.from("integrations").update({ status: "error", last_error: message }).eq("id", integrationId);
    throw e;
  }
}
