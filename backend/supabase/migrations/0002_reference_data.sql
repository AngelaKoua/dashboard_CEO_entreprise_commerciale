-- =============================================================================
-- 0002 — Référentiels par organisation
-- -----------------------------------------------------------------------------
-- Marchés, taux de change, produits & coûts, clients, fournisseurs, entrepôts,
-- transporteurs et canaux d'acquisition. Tout est configurable par l'entreprise :
-- aucune liste de pays, de devises ou de prestataires n'est figée dans le schéma.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Marchés : un pays, une région, une ville ou un point de vente.
-- ---------------------------------------------------------------------------
create table public.markets (
  id                     uuid primary key default gen_random_uuid(),
  organization_id        uuid not null references public.organizations (id) on delete cascade,
  code                   text not null check (code ~ '^[A-Za-z0-9_-]{1,32}$'),
  name                   text not null,
  country_code           char(2) check (country_code is null or country_code = upper(country_code)),
  currency_code          char(3) not null references public.currencies (code),
  -- Coût logistique par commande quand le coût réel du transporteur est inconnu
  -- (exprimé dans la devise du marché). NULL = utiliser uniquement le coût réel.
  default_delivery_cost  numeric(18, 4) check (default_delivery_cost is null or default_delivery_cost >= 0),
  is_active              boolean not null default true,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  unique (organization_id, code)
);

create trigger markets_touch before update on public.markets
  for each row execute function private.touch_updated_at();

-- ---------------------------------------------------------------------------
-- Taux de change vers la devise de base de l'organisation.
-- montant_base = montant * rate_to_base
-- Exemple (base EUR) : XOF → 0.001524 ; USD → 0.92
-- ---------------------------------------------------------------------------
create table public.fx_rates (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  currency_code    char(3) not null references public.currencies (code),
  rate_date        date not null,
  rate_to_base     numeric(24, 12) not null check (rate_to_base > 0),
  source           text not null default 'manual',
  created_at       timestamptz not null default now(),
  unique (organization_id, currency_code, rate_date)
);

create index fx_rates_lookup_idx on public.fx_rates (organization_id, currency_code, rate_date desc);

-- Dernier taux connu à une date donnée (1 si devise de base, NULL si inconnu).
create or replace function private.fx_rate(org uuid, currency char(3), at_date date)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when currency = (select o.base_currency from public.organizations o where o.id = org) then 1::numeric
    else (
      select r.rate_to_base
      from public.fx_rates r
      where r.organization_id = org
        and r.currency_code = currency
        and r.rate_date <= at_date
      order by r.rate_date desc
      limit 1
    )
  end;
$$;

-- Trigger générique : renseigne fx_to_base à partir de currency_code et de la
-- colonne de date passée en argument (TG_ARGV[0]), si l'appelant ne l'a pas fourni.
create or replace function private.set_fx_to_base()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_date date;
begin
  if new.fx_to_base is null and new.currency_code is not null then
    v_date := coalesce(((to_jsonb(new) ->> tg_argv[0])::timestamptz)::date, current_date);
    new.fx_to_base := private.fx_rate(new.organization_id, new.currency_code, v_date);
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- Entrepôts / points de stockage
-- ---------------------------------------------------------------------------
create table public.warehouses (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  market_id        uuid references public.markets (id) on delete set null,
  code             text not null,
  name             text not null,
  city             text,
  is_active        boolean not null default true,
  created_at       timestamptz not null default now(),
  unique (organization_id, code)
);

-- ---------------------------------------------------------------------------
-- Transporteurs / prestataires logistiques (remplace les tables par prestataire)
-- ---------------------------------------------------------------------------
create table public.carriers (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  name             text not null,
  kind             text not null default 'external'
                   check (kind in ('external', 'internal_fleet', 'postal', 'marketplace', 'pickup_point')),
  -- Le transporteur encaisse-t-il le paiement à la livraison pour le compte de l'entreprise ?
  collects_cash    boolean not null default false,
  is_active        boolean not null default true,
  created_at       timestamptz not null default now(),
  unique (organization_id, name)
);

-- Couverture transporteur ↔ marché (tarif par défaut optionnel).
create table public.carrier_markets (
  carrier_id       uuid not null references public.carriers (id) on delete cascade,
  market_id        uuid not null references public.markets (id) on delete cascade,
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  delivery_fee     numeric(18, 4) check (delivery_fee is null or delivery_fee >= 0),
  return_fee       numeric(18, 4) check (return_fee is null or return_fee >= 0),
  primary key (carrier_id, market_id)
);

-- ---------------------------------------------------------------------------
-- Canaux d'acquisition / de vente
-- ---------------------------------------------------------------------------
create table public.channels (
  id                uuid primary key default gen_random_uuid(),
  organization_id   uuid not null references public.organizations (id) on delete cascade,
  name              text not null,
  type              text not null
                    check (type in ('paid_ads', 'affiliate', 'organic', 'marketplace', 'retail_store',
                                    'direct_sales', 'email', 'social', 'referral', 'other')),
  -- Rémunération variable du canal (affiliés, marketplaces, commerciaux…)
  commission_type   text not null default 'none' check (commission_type in ('none', 'fixed', 'percent')),
  commission_value  numeric(18, 4) not null default 0 check (commission_value >= 0),
  is_active         boolean not null default true,
  created_at        timestamptz not null default now(),
  unique (organization_id, name)
);

-- ---------------------------------------------------------------------------
-- Produits et historique de coûts
-- ---------------------------------------------------------------------------
create table public.products (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  sku              text not null,
  name             text not null,
  category         text,
  unit             text not null default 'unit',
  -- Prix catalogue indicatif, dans la devise de base.
  list_price       numeric(18, 4) check (list_price is null or list_price >= 0),
  image_url        text,
  is_active        boolean not null default true,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  unique (organization_id, sku)
);

create trigger products_touch before update on public.products
  for each row execute function private.touch_updated_at();

-- Coût de revient unitaire (COGS), historisé. market_id NULL = coût valable partout.
create table public.product_costs (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  product_id       uuid not null references public.products (id) on delete cascade,
  market_id        uuid references public.markets (id) on delete cascade,
  unit_cost        numeric(18, 4) not null check (unit_cost >= 0),
  currency_code    char(3) not null references public.currencies (code),
  valid_from       date not null,
  created_at       timestamptz not null default now(),
  unique nulls not distinct (product_id, market_id, valid_from)
);

create index product_costs_lookup_idx on public.product_costs (product_id, valid_from desc);

-- Coût unitaire en devise de base à une date donnée (coût spécifique au marché prioritaire).
create or replace function private.product_unit_cost_base(p_product uuid, p_market uuid, at_date date)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select pc.unit_cost * private.fx_rate(pc.organization_id, pc.currency_code, at_date)
  from public.product_costs pc
  where pc.product_id = p_product
    and (pc.market_id = p_market or pc.market_id is null)
    and pc.valid_from <= at_date
  order by (pc.market_id is null), pc.valid_from desc
  limit 1;
$$;

-- ---------------------------------------------------------------------------
-- Clients et fournisseurs
-- ---------------------------------------------------------------------------
create table public.customers (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  market_id        uuid references public.markets (id) on delete set null,
  external_id      text,
  type             text not null default 'individual' check (type in ('individual', 'business')),
  name             text not null,
  email            text,
  phone            text,
  city             text,
  country_code     char(2),
  created_at       timestamptz not null default now(),
  unique (organization_id, external_id)
);

create index customers_org_market_idx on public.customers (organization_id, market_id);

create table public.suppliers (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  name             text not null,
  country_code     char(2),
  email            text,
  lead_time_days   integer check (lead_time_days is null or lead_time_days >= 0),
  created_at       timestamptz not null default now(),
  unique (organization_id, name)
);
