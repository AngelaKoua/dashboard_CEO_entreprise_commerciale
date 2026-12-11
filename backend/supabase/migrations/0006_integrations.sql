-- =============================================================================
-- 0006 — Intégrations génériques
-- -----------------------------------------------------------------------------
-- Pipeline : connecteur → raw_records (JSON brut, idempotent) → normalisation
-- (status_mappings + code applicatif) → tables métier (orders, marketing_spend…).
-- Remplace les tables et scripts « un par prestataire » : ajouter une source,
-- c'est ajouter une ligne `integrations` + ses correspondances de statuts.
-- Les secrets (clés API) ne sont jamais stockés ici en clair : uniquement une
-- référence vers Supabase Vault (credentials_secret_id).
-- =============================================================================

create table public.integrations (
  id                     uuid primary key default gen_random_uuid(),
  organization_id        uuid not null references public.organizations (id) on delete cascade,
  provider               text not null
                         check (provider in ('csv_import', 'webhook', 'shopify', 'woocommerce', 'stripe',
                                             'meta_ads', 'google_ads', 'tiktok_ads', 'carrier_api', 'custom')),
  name                   text not null,
  -- Paramètres non secrets : URL de boutique, mapping de colonnes CSV, marché par défaut…
  config                 jsonb not null default '{}'::jsonb,
  credentials_secret_id  uuid,
  -- Jeton aléatoire servant à authentifier les webhooks entrants
  webhook_secret         text not null default encode(gen_random_bytes(24), 'hex'),
  status                 text not null default 'active' check (status in ('active', 'paused', 'error', 'disconnected')),
  last_synced_at         timestamptz,
  last_error             text,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  unique (organization_id, name)
);

create trigger integrations_touch before update on public.integrations
  for each row execute function private.touch_updated_at();

alter table public.orders
  add constraint orders_integration_fk foreign key (integration_id)
  references public.integrations (id) on delete set null;
alter table public.marketing_spend
  add constraint marketing_spend_integration_fk foreign key (integration_id)
  references public.integrations (id) on delete set null;

create table public.sync_runs (
  id                uuid primary key default gen_random_uuid(),
  organization_id   uuid not null references public.organizations (id) on delete cascade,
  integration_id    uuid not null references public.integrations (id) on delete cascade,
  trigger_type      text not null default 'schedule' check (trigger_type in ('schedule', 'manual', 'webhook', 'upload')),
  status            text not null default 'running' check (status in ('running', 'succeeded', 'partial', 'failed')),
  started_at        timestamptz not null default now(),
  finished_at       timestamptz,
  records_received  integer not null default 0,
  records_upserted  integer not null default 0,
  records_failed    integer not null default 0,
  error             text
);

create index sync_runs_integration_idx on public.sync_runs (integration_id, started_at desc);

create table public.raw_records (
  id                bigint generated always as identity primary key,
  organization_id   uuid not null references public.organizations (id) on delete cascade,
  integration_id    uuid not null references public.integrations (id) on delete cascade,
  sync_run_id       uuid references public.sync_runs (id) on delete set null,
  entity_type       text not null check (entity_type in ('order', 'shipment', 'product', 'customer',
                                                         'marketing_spend', 'stock', 'payment', 'other')),
  external_id       text not null,
  payload           jsonb not null,
  payload_hash      text generated always as (md5(payload::text)) stored,
  received_at       timestamptz not null default now(),
  processed_at      timestamptz,
  error             text,
  unique (integration_id, entity_type, external_id)
);

create index raw_records_pending_idx on public.raw_records (integration_id, entity_type)
  where processed_at is null;

-- Traduction des statuts d'une source vers les statuts normalisés.
-- Ex. (transporteur X) "Livrée" → delivered ; "À rappeler" → pending ; "Retourner" → returned
create table public.status_mappings (
  id                     uuid primary key default gen_random_uuid(),
  organization_id        uuid not null references public.organizations (id) on delete cascade,
  integration_id         uuid not null references public.integrations (id) on delete cascade,
  source_status          text not null,
  order_status           public.order_status,
  payment_status         public.payment_status,
  -- Incrémente contact_attempts (ex. statut « injoignable »)
  counts_as_contact_attempt boolean not null default false,
  created_at             timestamptz not null default now(),
  check (order_status is not null or payment_status is not null or counts_as_contact_attempt),
  unique (integration_id, source_status)
);
