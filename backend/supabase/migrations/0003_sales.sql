-- =============================================================================
-- 0003 — Ventes : campagnes, commandes, lignes, événements, expéditions, retours
-- -----------------------------------------------------------------------------
-- Une seule table `orders` pour toutes les sources (site e-commerce, magasin,
-- commerciaux B2B, prestataires logistiques…). Les statuts propres à chaque
-- source sont traduits vers les statuts normalisés via `status_mappings` (0006).
--
-- Cycle de vie normalisé :
--   pending → confirmed → shipped → delivered
--          ↘ cancelled          ↘ returned
-- Le paiement est suivi séparément (payment_status), car selon le modèle
-- (paiement à la livraison, carte, virement à 30 jours…) il intervient
-- avant, pendant ou après la livraison.
-- =============================================================================

create type public.order_status as enum
  ('pending', 'confirmed', 'shipped', 'delivered', 'returned', 'cancelled');

create type public.payment_status as enum
  ('unpaid', 'partially_paid', 'paid', 'refunded');

-- ---------------------------------------------------------------------------
-- Campagnes marketing (rattachées à un canal)
-- ---------------------------------------------------------------------------
create table public.campaigns (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  channel_id       uuid not null references public.channels (id) on delete cascade,
  market_id        uuid references public.markets (id) on delete set null,
  external_id      text,
  name             text not null,
  status           text not null default 'active' check (status in ('draft', 'active', 'paused', 'ended')),
  started_on       date,
  ended_on         date,
  created_at       timestamptz not null default now(),
  unique (organization_id, channel_id, external_id)
);

-- ---------------------------------------------------------------------------
-- Commandes
-- ---------------------------------------------------------------------------
create table public.orders (
  id                 uuid primary key default gen_random_uuid(),
  organization_id    uuid not null references public.organizations (id) on delete cascade,
  order_number       text not null,
  -- Traçabilité de la source (import CSV, Shopify, transporteur…)
  integration_id     uuid,  -- FK ajoutée en 0006 (integrations)
  external_id        text,
  -- Dimensions
  market_id          uuid references public.markets (id) on delete set null,
  channel_id         uuid references public.channels (id) on delete set null,
  campaign_id        uuid references public.campaigns (id) on delete set null,
  customer_id        uuid references public.customers (id) on delete set null,
  warehouse_id       uuid references public.warehouses (id) on delete set null,
  carrier_id         uuid references public.carriers (id) on delete set null,
  sales_rep          text,
  -- Statuts
  status             public.order_status not null default 'pending',
  payment_status     public.payment_status not null default 'unpaid',
  payment_method     text not null default 'other'
                     check (payment_method in ('cash_on_delivery', 'card', 'bank_transfer', 'cash',
                                               'mobile_money', 'wallet', 'invoice', 'other')),
  fulfillment_type   text not null default 'delivery'
                     check (fulfillment_type in ('delivery', 'pickup', 'in_store', 'digital')),
  -- Montants (devise de la commande)
  currency_code      char(3) not null references public.currencies (code),
  fx_to_base         numeric(24, 12),
  subtotal           numeric(18, 4) not null default 0,
  discount_amount    numeric(18, 4) not null default 0,
  shipping_fee       numeric(18, 4) not null default 0,  -- facturé au client
  tax_amount         numeric(18, 4) not null default 0,
  total_amount       numeric(18, 4) not null default 0,
  commission_amount  numeric(18, 4) not null default 0,  -- dû au canal (affilié, marketplace…)
  -- Jalons du funnel (horodatés automatiquement quand le statut change)
  ordered_at         timestamptz not null default now(),
  confirmed_at       timestamptz,
  shipped_at         timestamptz,
  delivered_at       timestamptz,
  returned_at        timestamptz,
  cancelled_at       timestamptz,
  paid_at            timestamptz,
  payment_due_at     timestamptz,
  first_contact_at   timestamptz,
  contact_attempts   integer not null default 0 check (contact_attempts >= 0),
  notes              text,
  metadata           jsonb not null default '{}'::jsonb,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  unique (organization_id, order_number)
);

create unique index orders_external_idx on public.orders (organization_id, integration_id, external_id)
  where external_id is not null;
create index orders_org_ordered_idx  on public.orders (organization_id, ordered_at desc);
create index orders_org_status_idx   on public.orders (organization_id, status);
create index orders_org_market_idx   on public.orders (organization_id, market_id, ordered_at);
create index orders_org_channel_idx  on public.orders (organization_id, channel_id, ordered_at);
create index orders_customer_idx     on public.orders (customer_id);

create trigger orders_touch before update on public.orders
  for each row execute function private.touch_updated_at();

create trigger orders_fx before insert or update of currency_code, fx_to_base on public.orders
  for each row execute function private.set_fx_to_base('ordered_at');

-- Horodate automatiquement les jalons lors d'un changement de statut.
create or replace function private.orders_stamp_milestones()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'INSERT' or new.status is distinct from old.status then
    case new.status
      when 'confirmed' then new.confirmed_at := coalesce(new.confirmed_at, now());
      when 'shipped'   then
        new.confirmed_at := coalesce(new.confirmed_at, now());
        new.shipped_at   := coalesce(new.shipped_at, now());
      when 'delivered' then
        new.confirmed_at := coalesce(new.confirmed_at, now());
        new.delivered_at := coalesce(new.delivered_at, now());
      when 'returned'  then new.returned_at  := coalesce(new.returned_at, now());
      when 'cancelled' then new.cancelled_at := coalesce(new.cancelled_at, now());
      else null;
    end case;
  end if;
  if (tg_op = 'INSERT' or new.payment_status is distinct from old.payment_status)
     and new.payment_status = 'paid' then
    new.paid_at := coalesce(new.paid_at, now());
  end if;
  return new;
end;
$$;

create trigger orders_milestones before insert or update of status, payment_status on public.orders
  for each row execute function private.orders_stamp_milestones();

-- ---------------------------------------------------------------------------
-- Journal des événements (historique complet du funnel, audit)
-- ---------------------------------------------------------------------------
create table public.order_events (
  id               bigint generated always as identity primary key,
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  order_id         uuid not null references public.orders (id) on delete cascade,
  event_type       text not null,   -- created, confirmed, shipped, delivered, returned, cancelled, paid, …
  occurred_at      timestamptz not null,
  source           text not null default 'app',
  payload          jsonb,
  created_at       timestamptz not null default now()
);

create index order_events_order_idx on public.order_events (order_id, occurred_at);
create index order_events_org_type_idx on public.order_events (organization_id, event_type, occurred_at);

-- Écrit un événement pour chaque jalon nouvellement renseigné.
create or replace function private.orders_log_events()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) else '{}'::jsonb end;
  v_new jsonb := to_jsonb(new);
  v_col text;
begin
  if tg_op = 'INSERT' then
    insert into public.order_events (organization_id, order_id, event_type, occurred_at)
    values (new.organization_id, new.id, 'created', new.ordered_at);
  end if;

  foreach v_col in array array['confirmed_at', 'shipped_at', 'delivered_at', 'returned_at', 'cancelled_at', 'paid_at']
  loop
    if v_new ->> v_col is not null and v_old ->> v_col is null then
      insert into public.order_events (organization_id, order_id, event_type, occurred_at)
      values (new.organization_id, new.id, replace(v_col, '_at', ''), (v_new ->> v_col)::timestamptz);
    end if;
  end loop;
  return null;
end;
$$;

create trigger orders_events after insert or update on public.orders
  for each row execute function private.orders_log_events();

-- ---------------------------------------------------------------------------
-- Lignes de commande
-- ---------------------------------------------------------------------------
create table public.order_items (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  order_id         uuid not null references public.orders (id) on delete cascade,
  product_id       uuid references public.products (id) on delete set null,
  description      text,
  quantity         numeric(18, 4) not null check (quantity > 0),
  unit_price       numeric(18, 4) not null check (unit_price >= 0),   -- devise de la commande
  discount_amount  numeric(18, 4) not null default 0,
  line_total       numeric(18, 4) generated always as (quantity * unit_price - discount_amount) stored,
  -- Coût unitaire figé au moment de la commande, en devise de base (sensible)
  unit_cost_base   numeric(18, 4),
  created_at       timestamptz not null default now()
);

create index order_items_order_idx on public.order_items (order_id);
create index order_items_product_idx on public.order_items (organization_id, product_id);

create or replace function private.order_items_snapshot_cost()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_market uuid;
  v_date   date;
begin
  if new.unit_cost_base is null and new.product_id is not null then
    select o.market_id, o.ordered_at::date into v_market, v_date
    from public.orders o where o.id = new.order_id;
    new.unit_cost_base := private.product_unit_cost_base(new.product_id, v_market, coalesce(v_date, current_date));
  end if;
  return new;
end;
$$;

create trigger order_items_cost before insert on public.order_items
  for each row execute function private.order_items_snapshot_cost();

-- ---------------------------------------------------------------------------
-- Expéditions (une commande peut avoir plusieurs tentatives / colis)
-- ---------------------------------------------------------------------------
create table public.shipments (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  order_id         uuid not null references public.orders (id) on delete cascade,
  carrier_id       uuid references public.carriers (id) on delete set null,
  tracking_number  text,
  status           text not null default 'pending'
                   check (status in ('pending', 'in_transit', 'out_for_delivery', 'delivered', 'failed', 'returned')),
  attempts         integer not null default 0 check (attempts >= 0),
  shipped_at       timestamptz,
  delivered_at     timestamptz,
  -- Coût réel facturé par le transporteur (sensible)
  cost             numeric(18, 4) check (cost is null or cost >= 0),
  currency_code    char(3) references public.currencies (code),
  fx_to_base       numeric(24, 12),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create index shipments_order_idx on public.shipments (order_id);
create index shipments_org_carrier_idx on public.shipments (organization_id, carrier_id, shipped_at);

create trigger shipments_touch before update on public.shipments
  for each row execute function private.touch_updated_at();
create trigger shipments_fx before insert or update of currency_code, fx_to_base on public.shipments
  for each row execute function private.set_fx_to_base('shipped_at');

-- ---------------------------------------------------------------------------
-- Retours
-- ---------------------------------------------------------------------------
create table public.returns (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  order_id         uuid not null references public.orders (id) on delete cascade,
  reason           text check (reason in ('refused', 'unreachable', 'damaged', 'wrong_item',
                                          'not_as_described', 'changed_mind', 'other')),
  returned_at      timestamptz not null default now(),
  return_cost      numeric(18, 4) not null default 0 check (return_cost >= 0),
  refund_amount    numeric(18, 4) not null default 0 check (refund_amount >= 0),
  currency_code    char(3) references public.currencies (code),
  fx_to_base       numeric(24, 12),
  restocked        boolean not null default false,
  created_at       timestamptz not null default now()
);

create index returns_order_idx on public.returns (order_id);

create trigger returns_fx before insert or update of currency_code, fx_to_base on public.returns
  for each row execute function private.set_fx_to_base('returned_at');

-- ---------------------------------------------------------------------------
-- Dépenses marketing quotidiennes (Meta, Google, TikTok, affiliés au forfait…)
-- ---------------------------------------------------------------------------
create table public.marketing_spend (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  channel_id       uuid not null references public.channels (id) on delete cascade,
  campaign_id      uuid references public.campaigns (id) on delete cascade,
  market_id        uuid references public.markets (id) on delete set null,
  spend_date       date not null,
  spend            numeric(18, 4) not null default 0 check (spend >= 0),
  currency_code    char(3) not null references public.currencies (code),
  fx_to_base       numeric(24, 12),
  impressions      bigint not null default 0,
  clicks           bigint not null default 0,
  leads            bigint not null default 0,
  conversions      bigint not null default 0,
  integration_id   uuid,  -- FK ajoutée en 0006
  created_at       timestamptz not null default now(),
  unique nulls not distinct (organization_id, channel_id, campaign_id, market_id, spend_date)
);

create index marketing_spend_org_date_idx on public.marketing_spend (organization_id, spend_date);

create trigger marketing_spend_fx before insert or update of currency_code, fx_to_base on public.marketing_spend
  for each row execute function private.set_fx_to_base('spend_date');
