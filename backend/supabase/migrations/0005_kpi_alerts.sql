-- =============================================================================
-- 0005 — Pilotage : objectifs, règles d'alerte, alertes, conversations Copilot
-- -----------------------------------------------------------------------------
-- Les métriques sont identifiées par une clé texte (catalogue défini côté
-- application, lib/kpi/catalog.ts) pour pouvoir en ajouter sans migration.
-- Exemples : orders_delivered, revenue, contribution_margin, confirmation_rate,
-- delivery_rate, return_rate, cpa, roas, stock_coverage_days, cash_in_transit.
-- =============================================================================

create table public.kpi_targets (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  metric           text not null check (metric ~ '^[a-z][a-z0-9_]*$'),
  market_id        uuid references public.markets (id) on delete cascade,
  period           text not null default 'day' check (period in ('day', 'week', 'month', 'quarter', 'year')),
  target_value     numeric(18, 4) not null,
  valid_from       date not null default current_date,
  valid_to         date,
  created_at       timestamptz not null default now(),
  check (valid_to is null or valid_to >= valid_from),
  unique nulls not distinct (organization_id, metric, market_id, period, valid_from)
);

create table public.alert_rules (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  name             text not null,
  metric           text not null check (metric ~ '^[a-z][a-z0-9_]*$'),
  market_id        uuid references public.markets (id) on delete cascade,
  operator         text not null check (operator in ('lt', 'lte', 'gt', 'gte', 'drop_pct', 'rise_pct')),
  threshold        numeric(18, 4) not null,
  -- Fenêtre d'évaluation en jours (ex. taux de livraison sur 7 jours glissants)
  window_days      integer not null default 7 check (window_days between 1 and 365),
  severity         text not null default 'warning' check (severity in ('info', 'warning', 'critical')),
  is_enabled       boolean not null default true,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create trigger alert_rules_touch before update on public.alert_rules
  for each row execute function private.touch_updated_at();

create table public.alerts (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  rule_id          uuid references public.alert_rules (id) on delete set null,
  market_id        uuid references public.markets (id) on delete set null,
  severity         text not null check (severity in ('info', 'warning', 'critical')),
  metric           text not null,
  observed_value   numeric(18, 4),
  threshold        numeric(18, 4),
  title            text not null,
  message          text,
  context          jsonb not null default '{}'::jsonb,
  status           text not null default 'open' check (status in ('open', 'acknowledged', 'resolved')),
  triggered_at     timestamptz not null default now(),
  acknowledged_by  uuid references auth.users (id) on delete set null,
  resolved_at      timestamptz
);

create index alerts_org_status_idx on public.alerts (organization_id, status, triggered_at desc);
-- Une seule alerte ouverte par règle × marché (dédoublonnage).
create unique index alerts_open_unique_idx on public.alerts (rule_id, coalesce(market_id, '00000000-0000-0000-0000-000000000000'::uuid))
  where status = 'open' and rule_id is not null;

-- ---------------------------------------------------------------------------
-- Historique des conversations Copilot IA (par utilisateur)
-- ---------------------------------------------------------------------------
create table public.copilot_conversations (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  user_id          uuid not null references auth.users (id) on delete cascade,
  title            text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create table public.copilot_messages (
  id               bigint generated always as identity primary key,
  conversation_id  uuid not null references public.copilot_conversations (id) on delete cascade,
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  role             text not null check (role in ('user', 'assistant')),
  content          text not null,
  model            text,
  created_at       timestamptz not null default now()
);

create index copilot_messages_conv_idx on public.copilot_messages (conversation_id, created_at);
