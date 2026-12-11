-- =============================================================================
-- CEO Dashboard — installation complète (fichier généré, ne pas modifier)
-- Source : reset.sql, migrations/0001_tenancy.sql, migrations/0002_reference_data.sql, migrations/0003_sales.sql, migrations/0004_inventory_finance.sql, migrations/0005_kpi_alerts.sql, migrations/0006_integrations.sql, migrations/0007_analytics_views.sql, migrations/0008_rls.sql, migrations/0009_api_functions.sql, migrations/0010_api_grants.sql, migrations/0011_market_filters_and_service_role.sql, seed/demo_profiles.sql, seed/demo_generator.sql
-- ⚠️ Commence par supprimer les tables existantes du dashboard (reset.sql).
-- Ensuite, générer les données de démo (une requête à la fois) :
--   select private.seed_demo_organization('ecommerce_cod');
--   select private.seed_demo_organization('retail');
--   select private.seed_demo_organization('b2b');
-- =============================================================================

-- >>>>>>>>>>>>>>>> reset.sql
-- =============================================================================
-- ⚠️  RÉINITIALISATION — supprime TOUTES les tables et données du CEO Dashboard
-- -----------------------------------------------------------------------------
-- À utiliser pour repartir de zéro (ex. passage d'une version du schéma à une
-- autre pendant le développement). Ne touche pas aux comptes auth.users.
-- =============================================================================

drop trigger if exists on_auth_user_created on auth.users;

drop view if exists
  public.v_receivables, public.v_cash_balances, public.v_inventory_levels,
  public.v_product_daily, public.v_daily_metrics, public.v_order_economics
  cascade;

drop table if exists
  public.copilot_messages, public.copilot_conversations, public.alerts, public.alert_rules, public.kpi_targets,
  public.status_mappings, public.raw_records, public.sync_runs, public.integrations,
  public.expenses, public.cash_transactions, public.cash_accounts,
  public.stock_movements, public.inbound_shipment_items, public.inbound_shipments, public.inventory_settings,
  public.marketing_spend, public.returns, public.shipments, public.order_items, public.order_events, public.orders,
  public.campaigns, public.suppliers, public.customers, public.product_costs, public.products,
  public.channels, public.carrier_markets, public.carriers, public.warehouses, public.fx_rates, public.markets,
  public.invitations, public.memberships, public.organizations, public.profiles, public.currencies
  cascade;

do $$
declare
  f record;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('create_organization', 'accept_invitation', 'get_daily_metrics', 'get_carrier_metrics',
                        'get_product_metrics', 'get_expenses_summary', 'get_receivables_aging', 'get_cash_history')
  loop
    execute format('drop function if exists %s cascade', f.sig);
  end loop;
end;
$$;

drop type if exists public.org_role, public.order_status, public.payment_status cascade;

drop schema if exists private cascade;


-- >>>>>>>>>>>>>>>> migrations/0001_tenancy.sql
-- =============================================================================
-- 0001 — Socle multi-entreprises
-- -----------------------------------------------------------------------------
-- Chaque donnée métier appartient à une organisation (organization_id).
-- Un utilisateur Supabase (auth.users) peut être membre de plusieurs organisations
-- avec un rôle par organisation :
--   owner   : tous les droits, y compris gestion des membres et suppression
--   admin   : tous les droits sauf transfert / suppression de l'organisation
--   manager : lecture + écriture des données opérationnelles (pas la finance sensible)
--   analyst : lecture de tout (finance comprise), aucune écriture — ex. compte démo, comptable
--   member  : lecture seule des données opérationnelles (marges masquées côté API)
-- =============================================================================

create extension if not exists pgcrypto;

-- Schéma non exposé par l'API PostgREST : fonctions internes (SECURITY DEFINER).
create schema if not exists private;

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------
create type public.org_role as enum ('owner', 'admin', 'manager', 'analyst', 'member');

-- ---------------------------------------------------------------------------
-- Utilitaires génériques
-- ---------------------------------------------------------------------------
create or replace function private.touch_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- Devises (référentiel global, partagé par toutes les organisations)
-- ---------------------------------------------------------------------------
create table public.currencies (
  code        char(3) primary key check (code = upper(code)),
  name        text not null,
  symbol      text,
  decimals    smallint not null default 2 check (decimals between 0 and 4)
);

insert into public.currencies (code, name, symbol, decimals) values
  ('USD', 'US Dollar',              '$',    2),
  ('EUR', 'Euro',                   '€',    2),
  ('GBP', 'Pound Sterling',         '£',    2),
  ('CHF', 'Swiss Franc',            'CHF',  2),
  ('CAD', 'Canadian Dollar',        'CA$',  2),
  ('XOF', 'Franc CFA (BCEAO)',      'FCFA', 0),
  ('XAF', 'Franc CFA (BEAC)',       'FCFA', 0),
  ('MAD', 'Dirham marocain',        'MAD',  2),
  ('NGN', 'Nigerian Naira',         '₦',    2),
  ('GHS', 'Ghanaian Cedi',          'GH₵',  2),
  ('KES', 'Kenyan Shilling',        'KSh',  2),
  ('ZAR', 'South African Rand',     'R',    2),
  ('GNF', 'Franc guinéen',          'FG',   0),
  ('CDF', 'Franc congolais',        'FC',   2),
  ('AOA', 'Kwanza angolais',        'Kz',   2),
  ('TND', 'Dinar tunisien',         'DT',   3),
  ('DZD', 'Dinar algérien',         'DA',   2),
  ('EGP', 'Egyptian Pound',         'E£',   2),
  ('BRL', 'Real brésilien',         'R$',   2),
  ('MXN', 'Peso mexicain',          'MX$',  2),
  ('INR', 'Indian Rupee',           '₹',    2),
  ('JPY', 'Japanese Yen',           '¥',    0),
  ('CNY', 'Chinese Yuan',           '¥',    2),
  ('AED', 'UAE Dirham',             'AED',  2)
on conflict (code) do nothing;

-- ---------------------------------------------------------------------------
-- Profils utilisateurs (miroir de auth.users, préférences d'interface)
-- ---------------------------------------------------------------------------
create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  email       text,
  full_name   text,
  avatar_url  text,
  locale      text not null default 'fr' check (locale in ('fr', 'en')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create trigger profiles_touch before update on public.profiles
  for each row execute function private.touch_updated_at();

-- Création automatique du profil à l'inscription.
create or replace function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, email, full_name, locale)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1)),
    case when new.raw_user_meta_data ->> 'locale' = 'en' then 'en' else 'fr' end
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

-- Reprise des comptes créés avant l'installation (ou avant une réinstallation).
insert into public.profiles (id, email, full_name, locale)
select u.id,
       u.email,
       coalesce(u.raw_user_meta_data ->> 'full_name', split_part(u.email, '@', 1)),
       case when u.raw_user_meta_data ->> 'locale' = 'en' then 'en' else 'fr' end
from auth.users u
on conflict (id) do nothing;

-- ---------------------------------------------------------------------------
-- Organisations
-- ---------------------------------------------------------------------------
create table public.organizations (
  id               uuid primary key default gen_random_uuid(),
  name             text not null check (length(trim(name)) > 0),
  slug             text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  industry         text not null default 'other'
                   check (industry in ('ecommerce', 'retail', 'wholesale', 'services', 'manufacturing', 'other')),
  base_currency    char(3) not null default 'EUR' references public.currencies (code),
  timezone         text not null default 'Europe/Paris',
  default_locale   text not null default 'fr' check (default_locale in ('fr', 'en')),
  logo_url         text,
  brand_color      text check (brand_color is null or brand_color ~ '^#[0-9a-fA-F]{6}$'),
  -- Paramètres métier configurables (remplacent les constantes codées en dur) :
  -- objectif quotidien, modèle de coût logistique par défaut, etc.
  settings         jsonb not null default '{}'::jsonb,
  is_demo          boolean not null default false,
  created_by       uuid references auth.users (id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create trigger organizations_touch before update on public.organizations
  for each row execute function private.touch_updated_at();

-- ---------------------------------------------------------------------------
-- Appartenance utilisateur ↔ organisation
-- ---------------------------------------------------------------------------
create table public.memberships (
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  user_id          uuid not null references auth.users (id) on delete cascade,
  role             public.org_role not null default 'member',
  created_at       timestamptz not null default now(),
  primary key (organization_id, user_id),
  -- Relation explicite vers profiles : permet à l'API de joindre nom et e-mail des membres
  constraint memberships_profile_fk foreign key (user_id) references public.profiles (id) on delete cascade
);

create index memberships_user_idx on public.memberships (user_id);

-- Invitations en attente (l'utilisateur n'a peut-être pas encore de compte).
create table public.invitations (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  email            text not null,
  role             public.org_role not null default 'member' check (role <> 'owner'),
  token            text not null unique default encode(gen_random_bytes(24), 'hex'),
  invited_by       uuid references auth.users (id) on delete set null,
  expires_at       timestamptz not null default now() + interval '7 days',
  accepted_at      timestamptz,
  created_at       timestamptz not null default now(),
  unique (organization_id, email)
);

-- ---------------------------------------------------------------------------
-- Fonctions d'autorisation utilisées par les policies RLS.
-- SECURITY DEFINER pour éviter la récursion RLS sur memberships.
-- ---------------------------------------------------------------------------
create or replace function private.is_member(org uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.memberships m
    where m.organization_id = org and m.user_id = (select auth.uid())
  );
$$;

create or replace function private.has_role(org uuid, roles public.org_role[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.memberships m
    where m.organization_id = org
      and m.user_id = (select auth.uid())
      and m.role = any (roles)
  );
$$;

-- Raccourcis lisibles dans les policies.
create or replace function private.can_write(org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.has_role(org, array['owner', 'admin', 'manager']::public.org_role[]);
$$;

create or replace function private.is_admin(org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.has_role(org, array['owner', 'admin']::public.org_role[]);
$$;

-- Accès en lecture aux données financières sensibles (coûts, trésorerie, charges).
create or replace function private.can_read_financials(org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.has_role(org, array['owner', 'admin', 'analyst']::public.org_role[]);
$$;

grant usage on schema private to authenticated;
grant execute on function private.is_member(uuid), private.has_role(uuid, public.org_role[]),
  private.can_write(uuid), private.is_admin(uuid), private.can_read_financials(uuid) to authenticated;

-- Empêche de retirer / rétrograder le dernier owner d'une organisation.
create or replace function private.protect_last_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.role = 'owner'
     and (tg_op = 'DELETE' or new.role <> 'owner')
     and not exists (
       select 1 from public.memberships m
       where m.organization_id = old.organization_id
         and m.role = 'owner'
         and m.user_id <> old.user_id
     )
     -- autorise la cascade quand l'organisation elle-même est supprimée
     and exists (select 1 from public.organizations o where o.id = old.organization_id)
  then
    raise exception 'An organization must keep at least one owner'
      using errcode = 'P0001';
  end if;
  return coalesce(new, old);
end;
$$;

create trigger memberships_protect_last_owner
  before update or delete on public.memberships
  for each row execute function private.protect_last_owner();

-- ---------------------------------------------------------------------------
-- RPC exposées à l'application
-- ---------------------------------------------------------------------------

-- Crée une organisation et en fait l'utilisateur courant owner.
create or replace function public.create_organization(
  p_name text,
  p_slug text,
  p_base_currency char(3) default 'EUR',
  p_timezone text default 'Europe/Paris',
  p_industry text default 'other',
  p_locale text default 'fr'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_org uuid;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  insert into public.organizations (name, slug, base_currency, timezone, industry, default_locale, created_by)
  values (p_name, p_slug, upper(p_base_currency), p_timezone, p_industry, p_locale, v_uid)
  returning id into v_org;

  insert into public.memberships (organization_id, user_id, role)
  values (v_org, v_uid, 'owner');

  return v_org;
end;
$$;

-- Accepte une invitation (l'email du compte doit correspondre).
create or replace function public.accept_invitation(p_token text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
  v_inv   public.invitations;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select email into v_email from auth.users where id = v_uid;

  select * into v_inv from public.invitations
  where token = p_token and accepted_at is null and expires_at > now();

  if v_inv.id is null then
    raise exception 'Invitation invalid or expired' using errcode = 'P0002';
  end if;
  if lower(v_inv.email) <> lower(v_email) then
    raise exception 'Invitation was issued for another email' using errcode = '42501';
  end if;

  insert into public.memberships (organization_id, user_id, role)
  values (v_inv.organization_id, v_uid, v_inv.role)
  on conflict (organization_id, user_id) do update set role = excluded.role;

  update public.invitations set accepted_at = now() where id = v_inv.id;

  return v_inv.organization_id;
end;
$$;

revoke execute on function public.create_organization(text, text, char, text, text, text) from anon, public;
revoke execute on function public.accept_invitation(text) from anon, public;
grant execute on function public.create_organization(text, text, char, text, text, text) to authenticated;
grant execute on function public.accept_invitation(text) to authenticated;


-- >>>>>>>>>>>>>>>> migrations/0002_reference_data.sql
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


-- >>>>>>>>>>>>>>>> migrations/0003_sales.sql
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


-- >>>>>>>>>>>>>>>> migrations/0004_inventory_finance.sql
-- =============================================================================
-- 0004 — Stock & finance
-- -----------------------------------------------------------------------------
-- Stock : le journal des mouvements (stock_movements) est la source de vérité,
-- les niveaux sont calculés par une vue (0007). Les réceptions fournisseurs
-- passent par inbound_shipments.
-- Finance : un grand livre simple (cash_transactions) sur des comptes de
-- trésorerie (banque, caisse, portefeuille transporteur, prestataire de paiement).
-- Le « cash non rapatrié » d'un modèle paiement à la livraison = solde des
-- comptes de type carrier_wallet.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Paramètres de réapprovisionnement par produit × entrepôt
-- ---------------------------------------------------------------------------
create table public.inventory_settings (
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  product_id       uuid not null references public.products (id) on delete cascade,
  warehouse_id     uuid not null references public.warehouses (id) on delete cascade,
  safety_stock     numeric(18, 4) not null default 0 check (safety_stock >= 0),
  reorder_point    numeric(18, 4) check (reorder_point is null or reorder_point >= 0),
  lead_time_days   integer check (lead_time_days is null or lead_time_days >= 0),
  updated_at       timestamptz not null default now(),
  primary key (product_id, warehouse_id)
);

-- ---------------------------------------------------------------------------
-- Réceptions fournisseurs (stock entrant)
-- ---------------------------------------------------------------------------
create table public.inbound_shipments (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  supplier_id      uuid references public.suppliers (id) on delete set null,
  warehouse_id     uuid not null references public.warehouses (id) on delete cascade,
  reference        text not null,
  status           text not null default 'draft'
                   check (status in ('draft', 'ordered', 'in_transit', 'received', 'cancelled')),
  ordered_at       timestamptz,
  shipped_at       timestamptz,
  expected_at      timestamptz,
  received_at      timestamptz,
  freight_cost     numeric(18, 4) not null default 0 check (freight_cost >= 0),
  currency_code    char(3) references public.currencies (code),
  created_at       timestamptz not null default now(),
  unique (organization_id, reference)
);

create table public.inbound_shipment_items (
  id                   uuid primary key default gen_random_uuid(),
  organization_id      uuid not null references public.organizations (id) on delete cascade,
  inbound_shipment_id  uuid not null references public.inbound_shipments (id) on delete cascade,
  product_id           uuid not null references public.products (id) on delete cascade,
  quantity_sent        numeric(18, 4) not null check (quantity_sent >= 0),
  quantity_received    numeric(18, 4) check (quantity_received is null or quantity_received >= 0),
  quantity_damaged     numeric(18, 4) not null default 0 check (quantity_damaged >= 0),
  unit_cost            numeric(18, 4)
);

create index inbound_items_shipment_idx on public.inbound_shipment_items (inbound_shipment_id);

-- ---------------------------------------------------------------------------
-- Mouvements de stock (quantité signée : + entrée, − sortie)
-- ---------------------------------------------------------------------------
create table public.stock_movements (
  id               bigint generated always as identity primary key,
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  product_id       uuid not null references public.products (id) on delete cascade,
  warehouse_id     uuid not null references public.warehouses (id) on delete cascade,
  movement_type    text not null
                   check (movement_type in ('initial', 'inbound', 'sale', 'return', 'adjustment',
                                            'transfer_in', 'transfer_out', 'damaged')),
  quantity         numeric(18, 4) not null check (quantity <> 0),
  occurred_at      timestamptz not null default now(),
  order_id             uuid references public.orders (id) on delete set null,
  inbound_shipment_id  uuid references public.inbound_shipments (id) on delete set null,
  note             text,
  created_at       timestamptz not null default now(),
  check (
    (movement_type in ('initial', 'inbound', 'return', 'transfer_in') and quantity > 0)
    or (movement_type in ('sale', 'transfer_out', 'damaged') and quantity < 0)
    or movement_type = 'adjustment'
  )
);

create index stock_movements_lookup_idx
  on public.stock_movements (organization_id, product_id, warehouse_id, occurred_at);

-- ---------------------------------------------------------------------------
-- Comptes de trésorerie et grand livre
-- ---------------------------------------------------------------------------
create table public.cash_accounts (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  name             text not null,
  type             text not null
                   check (type in ('bank', 'cash', 'carrier_wallet', 'payment_provider', 'mobile_money', 'other')),
  currency_code    char(3) not null references public.currencies (code),
  market_id        uuid references public.markets (id) on delete set null,
  carrier_id       uuid references public.carriers (id) on delete set null,
  is_active        boolean not null default true,
  created_at       timestamptz not null default now(),
  unique (organization_id, name)
);

create table public.cash_transactions (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  account_id       uuid not null references public.cash_accounts (id) on delete cascade,
  type             text not null
                   check (type in ('opening_balance', 'collection', 'remittance_out', 'remittance_in',
                                   'expense', 'refund', 'fee', 'adjustment')),
  -- Montant signé dans la devise du compte (+ entrée, − sortie)
  amount           numeric(18, 4) not null,
  currency_code    char(3) not null references public.currencies (code),
  fx_to_base       numeric(24, 12),
  occurred_at      timestamptz not null default now(),
  status           text not null default 'completed' check (status in ('pending', 'completed', 'cancelled')),
  order_id         uuid references public.orders (id) on delete set null,
  -- Relie les deux jambes d'un transfert (sortie portefeuille → entrée banque)
  transfer_group   uuid,
  reference        text,
  note             text,
  created_at       timestamptz not null default now()
);

create index cash_tx_account_idx on public.cash_transactions (account_id, occurred_at);
create index cash_tx_org_idx on public.cash_transactions (organization_id, occurred_at);

create trigger cash_tx_fx before insert or update of currency_code, fx_to_base on public.cash_transactions
  for each row execute function private.set_fx_to_base('occurred_at');

-- ---------------------------------------------------------------------------
-- Charges d'exploitation (hors coût produit, logistique et publicité directe)
-- ---------------------------------------------------------------------------
create table public.expenses (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations (id) on delete cascade,
  market_id        uuid references public.markets (id) on delete set null,
  category         text not null
                   check (category in ('salaries', 'rent', 'utilities', 'software', 'logistics',
                                       'marketing', 'customer_service', 'fees', 'taxes', 'other')),
  description      text,
  amount           numeric(18, 4) not null check (amount >= 0),
  currency_code    char(3) not null references public.currencies (code),
  fx_to_base       numeric(24, 12),
  incurred_on      date not null,
  is_recurring     boolean not null default false,
  cash_account_id  uuid references public.cash_accounts (id) on delete set null,
  created_by       uuid references auth.users (id) on delete set null,
  created_at       timestamptz not null default now()
);

create index expenses_org_date_idx on public.expenses (organization_id, incurred_on);

create trigger expenses_fx before insert or update of currency_code, fx_to_base on public.expenses
  for each row execute function private.set_fx_to_base('incurred_on');


-- >>>>>>>>>>>>>>>> migrations/0005_kpi_alerts.sql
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


-- >>>>>>>>>>>>>>>> migrations/0006_integrations.sql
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


-- >>>>>>>>>>>>>>>> migrations/0007_analytics_views.sql
-- =============================================================================
-- 0007 — Vues analytiques
-- -----------------------------------------------------------------------------
-- Toutes les vues sont en security_invoker : elles s'exécutent avec les droits
-- de l'utilisateur, donc les policies RLS (0008) s'appliquent automatiquement.
-- Tous les montants *_base sont exprimés dans la devise de base de l'organisation.
--
-- Conventions de date (fuseau horaire de l'organisation) :
--   • les compteurs du funnel (orders_*) sont rattachés au jour de commande
--     (logique de cohorte : « sur les commandes passées ce jour-là, combien… ») ;
--   • les montants financiers sont rattachés au jour où ils sont réalisés
--     (livraison pour le chiffre d'affaires, retour pour le coût de retour) ;
--   • la dépense marketing est rattachée à son jour de dépense.
-- =============================================================================

grant execute on function private.fx_rate(uuid, char, date) to authenticated;
grant execute on function private.product_unit_cost_base(uuid, uuid, date) to authenticated;

-- ---------------------------------------------------------------------------
-- Économie unitaire de chaque commande
-- ---------------------------------------------------------------------------
create or replace view public.v_order_economics
with (security_invoker = true) as
select
  o.id                                                     as order_id,
  o.organization_id,
  o.order_number,
  o.market_id,
  o.channel_id,
  o.campaign_id,
  o.carrier_id,
  o.customer_id,
  o.status,
  o.payment_status,
  o.payment_method,
  o.fulfillment_type,
  o.ordered_at,
  (o.ordered_at   at time zone org.timezone)::date         as order_date,
  (o.delivered_at at time zone org.timezone)::date         as delivered_date,
  (o.returned_at  at time zone org.timezone)::date         as returned_date,
  (o.status <> 'pending' and o.status <> 'cancelled') or o.confirmed_at is not null as is_confirmed,
  o.status in ('shipped', 'delivered', 'returned') or o.shipped_at is not null      as is_shipped,
  o.status = 'delivered'                                   as is_delivered,
  o.status = 'returned'                                    as is_returned,
  o.status = 'cancelled'                                   as is_cancelled,
  o.payment_status = 'paid'                                as is_paid,
  o.contact_attempts,
  extract(epoch from (o.confirmed_at - o.ordered_at)) / 3600.0 as hours_to_confirm,
  extract(epoch from (o.delivered_at - o.ordered_at)) / 3600.0 as hours_to_deliver,
  coalesce(it.units, 0)                                    as units,
  o.fx_to_base is null                                     as missing_fx,
  o.total_amount * o.fx_to_base                            as gross_amount_base,
  -- Chiffre d'affaires réalisé (HT, à la livraison)
  case when o.status = 'delivered'
       then (o.total_amount - o.tax_amount) * o.fx_to_base else 0 end        as revenue_base,
  case when o.status = 'delivered'
       then coalesce(it.cogs_base, 0) else 0 end                            as cogs_base,
  -- Coût logistique : coût réel du transporteur sinon coût par défaut du marché
  case when o.fulfillment_type = 'delivery' and o.status in ('delivered', 'returned')
       then coalesce(sh.cost_base,
                     m.default_delivery_cost
                       * private.fx_rate(o.organization_id, m.currency_code, o.ordered_at::date),
                     0)
       else 0 end                                                           as logistics_cost_base,
  coalesce(rt.return_cost_base, 0)                                          as return_cost_base,
  case when o.status = 'delivered'
       then o.commission_amount * o.fx_to_base else 0 end                   as commission_base
from public.orders o
join public.organizations org on org.id = o.organization_id
left join public.markets m on m.id = o.market_id
left join lateral (
  select sum(oi.quantity) as units,
         sum(oi.quantity * oi.unit_cost_base) as cogs_base
  from public.order_items oi
  where oi.order_id = o.id
) it on true
left join lateral (
  select sum(s.cost * s.fx_to_base) as cost_base
  from public.shipments s
  where s.order_id = o.id and s.cost is not null
) sh on true
left join lateral (
  select sum(r.return_cost * coalesce(r.fx_to_base, o.fx_to_base)) as return_cost_base
  from public.returns r
  where r.order_id = o.id
) rt on true;

-- ---------------------------------------------------------------------------
-- Métriques quotidiennes par marché × canal (vue principale du dashboard)
-- ---------------------------------------------------------------------------
create or replace view public.v_daily_metrics
with (security_invoker = true) as
with facts as (
  -- Funnel, rattaché au jour de commande
  select e.organization_id, e.order_date as day, e.market_id, e.channel_id,
         1 as orders_created,
         e.is_confirmed::int as orders_confirmed,
         e.is_shipped::int   as orders_shipped,
         e.is_delivered::int as orders_delivered,
         e.is_returned::int  as orders_returned,
         e.is_cancelled::int as orders_cancelled,
         0 as deliveries,
         0::numeric as revenue_base, 0::numeric as cogs_base, 0::numeric as logistics_cost_base,
         0::numeric as return_cost_base, 0::numeric as commission_base,
         0::numeric as marketing_spend_base, 0::bigint as impressions, 0::bigint as clicks, 0::bigint as leads
  from public.v_order_economics e
  union all
  -- Finance des commandes livrées, au jour de livraison
  select e.organization_id, e.delivered_date, e.market_id, e.channel_id,
         0, 0, 0, 0, 0, 0,
         1,
         e.revenue_base, e.cogs_base, e.logistics_cost_base, 0, e.commission_base,
         0, 0, 0, 0
  from public.v_order_economics e
  where e.is_delivered and e.delivered_date is not null
  union all
  -- Coûts des commandes retournées, au jour du retour
  select e.organization_id, e.returned_date, e.market_id, e.channel_id,
         0, 0, 0, 0, 0, 0,
         0,
         0, 0, e.logistics_cost_base, e.return_cost_base, 0,
         0, 0, 0, 0
  from public.v_order_economics e
  where e.is_returned and e.returned_date is not null
  union all
  -- Dépense marketing
  select ms.organization_id, ms.spend_date, ms.market_id, ms.channel_id,
         0, 0, 0, 0, 0, 0,
         0,
         0, 0, 0, 0, 0,
         ms.spend * ms.fx_to_base, ms.impressions, ms.clicks, ms.leads
  from public.marketing_spend ms
)
select
  organization_id,
  day,
  market_id,
  channel_id,
  sum(orders_created)::int      as orders_created,
  sum(orders_confirmed)::int    as orders_confirmed,
  sum(orders_shipped)::int      as orders_shipped,
  sum(orders_delivered)::int    as orders_delivered,
  sum(orders_returned)::int     as orders_returned,
  sum(orders_cancelled)::int    as orders_cancelled,
  sum(deliveries)::int          as deliveries,
  sum(revenue_base)             as revenue_base,
  sum(cogs_base)                as cogs_base,
  sum(logistics_cost_base)      as logistics_cost_base,
  sum(return_cost_base)         as return_cost_base,
  sum(commission_base)          as commission_base,
  sum(marketing_spend_base)     as marketing_spend_base,
  sum(impressions)::bigint      as impressions,
  sum(clicks)::bigint           as clicks,
  sum(leads)::bigint            as leads,
  sum(revenue_base) - sum(cogs_base) - sum(logistics_cost_base) - sum(return_cost_base)
    - sum(commission_base) - sum(marketing_spend_base)              as contribution_margin_base
from facts
group by organization_id, day, market_id, channel_id;

-- ---------------------------------------------------------------------------
-- Performance par produit (au jour de livraison)
-- ---------------------------------------------------------------------------
create or replace view public.v_product_daily
with (security_invoker = true) as
select
  oi.organization_id,
  oi.product_id,
  e.market_id,
  e.order_date as day,
  count(distinct oi.order_id)::int                                         as orders,
  sum(oi.quantity)                                                         as units_ordered,
  sum(oi.quantity) filter (where e.is_delivered)                           as units_delivered,
  sum(oi.quantity) filter (where e.is_returned)                            as units_returned,
  sum(oi.line_total * coalesce(o.fx_to_base, 0)) filter (where e.is_delivered) as revenue_base,
  sum(oi.quantity * oi.unit_cost_base) filter (where e.is_delivered)       as cogs_base
from public.order_items oi
join public.orders o on o.id = oi.order_id
join public.v_order_economics e on e.order_id = oi.order_id
group by oi.organization_id, oi.product_id, e.market_id, e.order_date;

-- ---------------------------------------------------------------------------
-- Niveaux de stock, rotation et couverture
-- ---------------------------------------------------------------------------
create or replace view public.v_inventory_levels
with (security_invoker = true) as
with mv as (
  select
    sm.organization_id, sm.product_id, sm.warehouse_id,
    sum(sm.quantity) as on_hand,
    -sum(sm.quantity) filter (where sm.movement_type = 'sale' and sm.occurred_at >= now() - interval '30 days') as sold_30d,
    max(sm.occurred_at) filter (where sm.movement_type = 'inbound') as last_inbound_at
  from public.stock_movements sm
  group by sm.organization_id, sm.product_id, sm.warehouse_id
),
incoming as (
  select ib.organization_id, ii.product_id, ib.warehouse_id,
         sum(ii.quantity_sent - ii.quantity_damaged) as incoming_qty,
         min(ib.expected_at) as next_arrival_at
  from public.inbound_shipments ib
  join public.inbound_shipment_items ii on ii.inbound_shipment_id = ib.id
  where ib.status in ('ordered', 'in_transit')
  group by ib.organization_id, ii.product_id, ib.warehouse_id
)
select
  mv.organization_id,
  mv.product_id,
  mv.warehouse_id,
  w.market_id,
  mv.on_hand,
  coalesce(inc.incoming_qty, 0)                                 as incoming_qty,
  inc.next_arrival_at,
  mv.last_inbound_at,
  coalesce(mv.sold_30d, 0)                                      as sold_30d,
  round(coalesce(mv.sold_30d, 0) / 30.0, 2)                     as avg_daily_sales,
  case when coalesce(mv.sold_30d, 0) > 0
       then round(mv.on_hand / (mv.sold_30d / 30.0), 1) end     as coverage_days,
  coalesce(s.safety_stock, 0)                                   as safety_stock,
  s.reorder_point,
  coalesce(s.lead_time_days, 14)                                as lead_time_days,
  -- Réappro nécessaire si le stock (avec l'entrant) ne couvre pas le délai + stock de sécurité
  (mv.on_hand + coalesce(inc.incoming_qty, 0))
    < coalesce(s.reorder_point,
               coalesce(mv.sold_30d, 0) / 30.0 * coalesce(s.lead_time_days, 14) + coalesce(s.safety_stock, 0))
                                                                as needs_reorder,
  mv.on_hand <= 0                                               as is_out_of_stock
from mv
join public.warehouses w on w.id = mv.warehouse_id
left join incoming inc
  on inc.product_id = mv.product_id and inc.warehouse_id = mv.warehouse_id
left join public.inventory_settings s
  on s.product_id = mv.product_id and s.warehouse_id = mv.warehouse_id;

-- ---------------------------------------------------------------------------
-- Soldes de trésorerie
-- ---------------------------------------------------------------------------
create or replace view public.v_cash_balances
with (security_invoker = true) as
select
  a.organization_id,
  a.id                 as account_id,
  a.name,
  a.type,
  a.currency_code,
  a.market_id,
  a.carrier_id,
  coalesce(sum(t.amount) filter (where t.status = 'completed'), 0) as balance,
  coalesce(sum(t.amount) filter (where t.status = 'pending'), 0)   as pending,
  coalesce(sum(t.amount) filter (where t.status = 'completed'), 0)
    * private.fx_rate(a.organization_id, a.currency_code, current_date) as balance_base,
  max(t.occurred_at) filter (where t.type = 'remittance_out')      as last_remittance_at
from public.cash_accounts a
left join public.cash_transactions t on t.account_id = a.id
group by a.id;

-- ---------------------------------------------------------------------------
-- Commandes livrées en paiement à la livraison mais pas encore encaissées
-- (créances clients / transporteurs)
-- ---------------------------------------------------------------------------
create or replace view public.v_receivables
with (security_invoker = true) as
select
  o.organization_id,
  o.id as order_id,
  o.order_number,
  o.market_id,
  o.carrier_id,
  o.customer_id,
  o.payment_method,
  o.delivered_at,
  o.payment_due_at,
  o.total_amount,
  o.currency_code,
  o.total_amount * o.fx_to_base as amount_base,
  greatest(0, extract(day from now() - coalesce(o.payment_due_at, o.delivered_at)))::int as days_outstanding
from public.orders o
where o.status = 'delivered'
  and o.payment_status in ('unpaid', 'partially_paid');


-- >>>>>>>>>>>>>>>> migrations/0008_rls.sql
-- =============================================================================
-- 0008 — Row Level Security
-- -----------------------------------------------------------------------------
-- Isolation stricte entre organisations : un utilisateur ne voit que les lignes
-- des organisations dont il est membre.
--
-- Trois niveaux de tables :
--   • opérationnelles : lecture = tout membre ; écriture = owner/admin/manager
--   • sensibles (coûts, trésorerie, charges, intégrations) : lecture owner/admin/analyst,
--     écriture owner/admin
--   • techniques (journal d'événements, raw_records, sync_runs) : lecture owner/admin/analyst,
--     écriture réservée au service_role (jobs de synchronisation, triggers)
-- Les marges calculées dans les vues restent visibles aux membres qui lisent
-- order_items : le masquage fin des marges pour le rôle `member` est appliqué
-- côté API (comme le gating CEO/équipe de la version d'origine).
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Tables globales / comptes
-- ---------------------------------------------------------------------------
alter table public.currencies enable row level security;
create policy currencies_read on public.currencies
  for select to authenticated using (true);

alter table public.profiles enable row level security;
create policy profiles_read on public.profiles
  for select to authenticated using (
    id = (select auth.uid())
    or exists (
      select 1 from public.memberships mine
      join public.memberships theirs on theirs.organization_id = mine.organization_id
      where mine.user_id = (select auth.uid()) and theirs.user_id = profiles.id
    )
  );
create policy profiles_update_self on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

alter table public.organizations enable row level security;
create policy organizations_read on public.organizations
  for select to authenticated using (private.is_member(id));
create policy organizations_update on public.organizations
  for update to authenticated
  using (private.is_admin(id)) with check (private.is_admin(id));
create policy organizations_delete on public.organizations
  for delete to authenticated
  using (private.has_role(id, array['owner']::public.org_role[]));
-- Pas de policy INSERT : création via la RPC public.create_organization().

alter table public.memberships enable row level security;
create policy memberships_read on public.memberships
  for select to authenticated using (private.is_member(organization_id));
create policy memberships_admin_write on public.memberships
  for all to authenticated
  using (private.is_admin(organization_id))
  with check (
    private.is_admin(organization_id)
    -- seul un owner peut nommer un autre owner
    and (role <> 'owner' or private.has_role(organization_id, array['owner']::public.org_role[]))
  );
create policy memberships_leave on public.memberships
  for delete to authenticated using (user_id = (select auth.uid()));

alter table public.invitations enable row level security;
create policy invitations_admin on public.invitations
  for all to authenticated
  using (private.is_admin(organization_id))
  with check (private.is_admin(organization_id));

-- ---------------------------------------------------------------------------
-- Policies génériques, appliquées en boucle
-- ---------------------------------------------------------------------------
do $$
declare
  t text;
  operational text[] := array[
    'markets', 'warehouses', 'carriers', 'carrier_markets', 'channels', 'products',
    'customers', 'suppliers', 'campaigns', 'orders', 'order_items', 'shipments', 'returns',
    'marketing_spend', 'inventory_settings', 'inbound_shipments', 'inbound_shipment_items',
    'stock_movements', 'kpi_targets', 'alert_rules', 'alerts', 'fx_rates'
  ];
  sensitive text[] := array[
    'product_costs', 'cash_accounts', 'cash_transactions', 'expenses',
    'integrations', 'status_mappings'
  ];
  technical text[] := array['order_events', 'raw_records', 'sync_runs'];
begin
  foreach t in array operational loop
    execute format('alter table public.%I enable row level security', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (private.is_member(organization_id))',
      t || '_read', t);
    execute format(
      'create policy %I on public.%I for insert to authenticated with check (private.can_write(organization_id))',
      t || '_insert', t);
    execute format(
      'create policy %I on public.%I for update to authenticated using (private.can_write(organization_id)) with check (private.can_write(organization_id))',
      t || '_update', t);
    execute format(
      'create policy %I on public.%I for delete to authenticated using (private.can_write(organization_id))',
      t || '_delete', t);
  end loop;

  foreach t in array sensitive loop
    execute format('alter table public.%I enable row level security', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (private.can_read_financials(organization_id))',
      t || '_read', t);
    execute format(
      'create policy %I on public.%I for insert to authenticated with check (private.is_admin(organization_id))',
      t || '_insert', t);
    execute format(
      'create policy %I on public.%I for update to authenticated using (private.is_admin(organization_id)) with check (private.is_admin(organization_id))',
      t || '_update', t);
    execute format(
      'create policy %I on public.%I for delete to authenticated using (private.is_admin(organization_id))',
      t || '_delete', t);
  end loop;

  foreach t in array technical loop
    execute format('alter table public.%I enable row level security', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (private.can_read_financials(organization_id))',
      t || '_read', t);
  end loop;
end;
$$;

-- Les membres voient le journal de leurs commandes (historique d'une commande).
create policy order_events_member_read on public.order_events
  for select to authenticated using (private.is_member(organization_id));

-- ---------------------------------------------------------------------------
-- Copilot : chaque utilisateur ne voit que ses conversations
-- ---------------------------------------------------------------------------
alter table public.copilot_conversations enable row level security;
create policy copilot_conversations_own on public.copilot_conversations
  for all to authenticated
  using (user_id = (select auth.uid()) and private.is_member(organization_id))
  with check (user_id = (select auth.uid()) and private.is_member(organization_id));

alter table public.copilot_messages enable row level security;
create policy copilot_messages_own on public.copilot_messages
  for all to authenticated
  using (exists (
    select 1 from public.copilot_conversations c
    where c.id = conversation_id and c.user_id = (select auth.uid())
  ))
  with check (exists (
    select 1 from public.copilot_conversations c
    where c.id = conversation_id and c.user_id = (select auth.uid())
  ));

-- ---------------------------------------------------------------------------
-- Aucun accès anonyme aux données métier
-- ---------------------------------------------------------------------------
revoke all on all tables in schema public from anon;


-- >>>>>>>>>>>>>>>> migrations/0009_api_functions.sql
-- =============================================================================
-- 0009 — Fonctions d'agrégation appelées par l'application (RPC)
-- -----------------------------------------------------------------------------
-- Pourquoi des fonctions plutôt que des SELECT sur les vues ?
--   • elles bornent la lecture des commandes à la période demandée (index sur
--     ordered_at) au lieu de recalculer la vue pour tout l'historique ;
--   • elles renvoient des agrégats compacts (jsonb / quelques lignes), sans être
--     limitées par le plafond de lignes de l'API PostgREST.
-- Toutes sont SECURITY INVOKER : la RLS s'applique, un non-membre obtient un
-- résultat vide. Le calcul des indicateurs dérivés (taux, ROAS, objectifs…) est
-- fait côté application (lib/kpi), testé unitairement.
-- =============================================================================

-- Les commandes livrées / retournées dans la période peuvent avoir été passées
-- avant : on remonte de 60 jours pour les retrouver.
create or replace function private.order_window(p_org uuid, p_from date, p_to date,
                                                out lo timestamptz, out hi timestamptz)
language sql stable security definer set search_path = '' as $$
  select ((p_from - 60)::timestamp at time zone o.timezone),
         ((p_to + 1)::timestamp at time zone o.timezone)
  from public.organizations o where o.id = p_org;
$$;

grant execute on function private.order_window(uuid, date, date) to authenticated;

-- ---------------------------------------------------------------------------
-- Métriques quotidiennes par marché × canal, format compact :
-- [day, market_id, channel_id, created, confirmed, shipped, delivered, returned,
--  cancelled, deliveries, revenue, cogs, logistics, return_cost, commission,
--  spend, impressions, clicks, leads, returns]
-- `deliveries` et `returns` sont comptés à leur date d'événement (livraison,
-- retour) ; les autres compteurs du funnel par cohorte (date de commande).
-- ---------------------------------------------------------------------------
create or replace function public.get_daily_metrics(p_org uuid, p_from date, p_to date)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  with w as (
    select * from private.order_window(p_org, p_from, p_to)
  ), e as (
    select v.*
    from v_order_economics v, w
    where v.organization_id = p_org and v.ordered_at >= w.lo and v.ordered_at < w.hi
  ), facts as (
    select order_date as day, market_id, channel_id,
           1 as created, is_confirmed::int as confirmed, is_shipped::int as shipped,
           is_delivered::int as delivered, is_returned::int as returned, is_cancelled::int as cancelled,
           0 as deliveries, 0::numeric as revenue, 0::numeric as cogs, 0::numeric as logistics,
           0::numeric as return_cost, 0::numeric as commission,
           0::numeric as spend, 0::bigint as impressions, 0::bigint as clicks, 0::bigint as leads,
           0 as returns
    from e where order_date between p_from and p_to
    union all
    select delivered_date, market_id, channel_id, 0, 0, 0, 0, 0, 0, 1,
           revenue_base, cogs_base, logistics_cost_base, 0, commission_base, 0, 0, 0, 0, 0
    from e where is_delivered and delivered_date between p_from and p_to
    union all
    select returned_date, market_id, channel_id, 0, 0, 0, 0, 0, 0, 0,
           0, 0, logistics_cost_base, return_cost_base, 0, 0, 0, 0, 0, 1
    from e where is_returned and returned_date between p_from and p_to
    union all
    select spend_date, market_id, channel_id, 0, 0, 0, 0, 0, 0, 0,
           0, 0, 0, 0, 0, spend * fx_to_base, impressions, clicks, leads, 0
    from marketing_spend
    where organization_id = p_org and spend_date between p_from and p_to
  ), agg as (
    select day, market_id, channel_id,
           sum(created) as created, sum(confirmed) as confirmed, sum(shipped) as shipped,
           sum(delivered) as delivered, sum(returned) as returned, sum(cancelled) as cancelled,
           sum(deliveries) as deliveries,
           round(sum(revenue), 2) as revenue, round(sum(cogs), 2) as cogs,
           round(sum(logistics), 2) as logistics, round(sum(return_cost), 2) as return_cost,
           round(sum(commission), 2) as commission, round(sum(spend), 2) as spend,
           sum(impressions) as impressions, sum(clicks) as clicks, sum(leads) as leads,
           sum(returns) as returns
    from facts
    group by day, market_id, channel_id
  )
  select coalesce(jsonb_agg(jsonb_build_array(
           day, market_id, channel_id, created, confirmed, shipped, delivered, returned, cancelled,
           deliveries, revenue, cogs, logistics, return_cost, commission, spend, impressions, clicks, leads, returns
         ) order by day), '[]'::jsonb)
  from agg;
$$;

-- ---------------------------------------------------------------------------
-- Performance logistique par transporteur (cohorte : commandes passées dans la période)
-- ---------------------------------------------------------------------------
create or replace function public.get_carrier_metrics(p_org uuid, p_from date, p_to date)
returns table (
  carrier_id uuid,
  shipped integer,
  delivered integer,
  returned integer,
  in_transit integer,
  avg_hours_to_deliver numeric,
  logistics_cost_base numeric,
  return_cost_base numeric
)
language sql
stable
security invoker
set search_path = public
as $$
  select e.carrier_id,
         count(*) filter (where e.is_shipped)::int,
         count(*) filter (where e.is_delivered)::int,
         count(*) filter (where e.is_returned)::int,
         count(*) filter (where e.status = 'shipped')::int,
         round(avg(e.hours_to_deliver) filter (where e.is_delivered)::numeric, 1),
         round(sum(e.logistics_cost_base), 2),
         round(sum(e.return_cost_base), 2)
  from v_order_economics e, private.order_window(p_org, p_from, p_to) w
  where e.organization_id = p_org
    and e.ordered_at >= w.lo and e.ordered_at < w.hi
    and e.order_date between p_from and p_to
    and e.carrier_id is not null
  group by e.carrier_id;
$$;

-- ---------------------------------------------------------------------------
-- Performance par produit (cohorte : commandes passées dans la période)
-- ---------------------------------------------------------------------------
create or replace function public.get_product_metrics(p_org uuid, p_from date, p_to date)
returns table (
  product_id uuid,
  orders integer,
  units_ordered numeric,
  units_delivered numeric,
  units_returned numeric,
  revenue_base numeric,
  cogs_base numeric
)
language sql
stable
security invoker
set search_path = public
as $$
  select oi.product_id,
         count(distinct oi.order_id)::int,
         sum(oi.quantity),
         coalesce(sum(oi.quantity) filter (where o.status = 'delivered'), 0),
         coalesce(sum(oi.quantity) filter (where o.status = 'returned'), 0),
         round(coalesce(sum(oi.line_total * o.fx_to_base) filter (where o.status = 'delivered'), 0), 2),
         round(coalesce(sum(oi.quantity * oi.unit_cost_base) filter (where o.status = 'delivered'), 0), 2)
  from order_items oi
  join orders o on o.id = oi.order_id
  join organizations org on org.id = o.organization_id
  where o.organization_id = p_org
    and o.ordered_at >= (p_from::timestamp at time zone org.timezone)
    and o.ordered_at <  ((p_to + 1)::timestamp at time zone org.timezone)
  group by oi.product_id;
$$;

-- ---------------------------------------------------------------------------
-- Charges d'exploitation de la période, par catégorie
-- ---------------------------------------------------------------------------
create or replace function public.get_expenses_summary(p_org uuid, p_from date, p_to date)
returns table (category text, amount_base numeric)
language sql
stable
security invoker
set search_path = public
as $$
  select e.category, round(sum(e.amount * e.fx_to_base), 2)
  from expenses e
  where e.organization_id = p_org and e.incurred_on between p_from and p_to
  group by e.category;
$$;

-- ---------------------------------------------------------------------------
-- Créances clients par ancienneté
-- ---------------------------------------------------------------------------
create or replace function public.get_receivables_aging(p_org uuid)
returns table (bucket text, orders integer, amount_base numeric)
language sql
stable
security invoker
set search_path = public
as $$
  select case
           when r.payment_due_at is not null and r.payment_due_at > now() then 'not_due'
           when r.days_outstanding <= 30 then '0_30'
           when r.days_outstanding <= 60 then '31_60'
           when r.days_outstanding <= 90 then '61_90'
           else '90_plus'
         end,
         count(*)::int,
         round(sum(r.amount_base), 2)
  from v_receivables r
  where r.organization_id = p_org
  group by 1;
$$;

-- ---------------------------------------------------------------------------
-- Évolution quotidienne de la trésorerie : disponible (banque, caisse,
-- prestataires de paiement) vs en transit (portefeuilles transporteurs)
-- ---------------------------------------------------------------------------
create or replace function public.get_cash_history(p_org uuid, p_from date, p_to date)
returns table (day date, available_base numeric, in_transit_base numeric)
language sql
stable
security invoker
set search_path = public
as $$
  with org as (
    select timezone from organizations where id = p_org
  ), tx as (
    select (t.occurred_at at time zone org.timezone)::date as d,
           sum(t.amount * coalesce(t.fx_to_base, 0)) filter (where a.type <> 'carrier_wallet') as available,
           sum(t.amount * coalesce(t.fx_to_base, 0)) filter (where a.type = 'carrier_wallet') as in_transit
    from cash_transactions t
    join cash_accounts a on a.id = t.account_id
    cross join org
    where t.organization_id = p_org and t.status = 'completed'
    group by 1
  ), days as (
    select d::date as day
    from generate_series(least(p_from, (select min(d) from tx)), p_to, interval '1 day') d
  ), running as (
    select days.day,
           sum(coalesce(tx.available, 0))  over (order by days.day) as available_base,
           sum(coalesce(tx.in_transit, 0)) over (order by days.day) as in_transit_base
    from days left join tx on tx.d = days.day
  )
  select day, round(available_base, 2), round(in_transit_base, 2)
  from running
  where day between p_from and p_to
  order by day;
$$;

revoke execute on function public.get_daily_metrics(uuid, date, date) from anon, public;
revoke execute on function public.get_carrier_metrics(uuid, date, date) from anon, public;
revoke execute on function public.get_product_metrics(uuid, date, date) from anon, public;
revoke execute on function public.get_expenses_summary(uuid, date, date) from anon, public;
revoke execute on function public.get_receivables_aging(uuid) from anon, public;
revoke execute on function public.get_cash_history(uuid, date, date) from anon, public;

grant execute on function public.get_daily_metrics(uuid, date, date) to authenticated;
grant execute on function public.get_carrier_metrics(uuid, date, date) to authenticated;
grant execute on function public.get_product_metrics(uuid, date, date) to authenticated;
grant execute on function public.get_expenses_summary(uuid, date, date) to authenticated;
grant execute on function public.get_receivables_aging(uuid) to authenticated;
grant execute on function public.get_cash_history(uuid, date, date) to authenticated;


-- >>>>>>>>>>>>>>>> migrations/0010_api_grants.sql
-- =============================================================================
-- 0010 — Droits d'accès de l'API (Data API Supabase / PostgREST)
-- -----------------------------------------------------------------------------
-- Les projets Supabase récents n'exposent plus automatiquement les nouvelles
-- tables aux rôles de l'API. On accorde explicitement les privilèges : la RLS
-- (0008) reste le garde-fou ligne par ligne, ces GRANT ne font qu'ouvrir la porte.
-- `anon` (visiteur non connecté) n'a accès à aucune donnée métier.
-- =============================================================================

grant usage on schema public to anon, authenticated, service_role;

grant select, insert, update, delete on all tables in schema public to authenticated, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant execute on all functions in schema public to authenticated, service_role;

revoke all on all tables in schema public from anon;
revoke execute on all functions in schema public from anon;

-- Les futures tables créées par ce même rôle reçoivent les mêmes droits.
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated, service_role;
alter default privileges in schema public grant usage, select on sequences to authenticated, service_role;
alter default privileges in schema public grant execute on functions to authenticated, service_role;


-- >>>>>>>>>>>>>>>> migrations/0011_market_filters_and_service_role.sql
-- =============================================================================
-- 0011 — Filtre marché sur les métriques transporteurs / produits,
--        droits du service_role sur les fonctions internes
-- -----------------------------------------------------------------------------
-- • get_carrier_metrics et get_product_metrics acceptent un marché optionnel
--   (le filtre « Marché » de l'interface s'applique désormais à ces tableaux).
-- • Le service_role (webhooks d'intégration, jobs serveur) écrit dans les tables
--   métier : ses insertions déclenchent des triggers qui appellent les fonctions
--   du schéma `private` (taux de change, coûts, journal) — il lui faut l'accès.
-- Rejouable : peut être exécutée seule sur une base déjà installée.
-- =============================================================================

grant usage on schema private to service_role;
grant execute on all functions in schema private to service_role;

drop function if exists public.get_carrier_metrics(uuid, date, date);
drop function if exists public.get_product_metrics(uuid, date, date);

create or replace function public.get_carrier_metrics(p_org uuid, p_from date, p_to date, p_market uuid default null)
returns table (
  carrier_id uuid,
  shipped integer,
  delivered integer,
  returned integer,
  in_transit integer,
  avg_hours_to_deliver numeric,
  logistics_cost_base numeric,
  return_cost_base numeric
)
language sql
stable
security invoker
set search_path = public
as $$
  select e.carrier_id,
         count(*) filter (where e.is_shipped)::int,
         count(*) filter (where e.is_delivered)::int,
         count(*) filter (where e.is_returned)::int,
         count(*) filter (where e.status = 'shipped')::int,
         round(avg(e.hours_to_deliver) filter (where e.is_delivered)::numeric, 1),
         round(sum(e.logistics_cost_base), 2),
         round(sum(e.return_cost_base), 2)
  from v_order_economics e, private.order_window(p_org, p_from, p_to) w
  where e.organization_id = p_org
    and e.ordered_at >= w.lo and e.ordered_at < w.hi
    and e.order_date between p_from and p_to
    and e.carrier_id is not null
    and (p_market is null or e.market_id = p_market)
  group by e.carrier_id;
$$;

create or replace function public.get_product_metrics(p_org uuid, p_from date, p_to date, p_market uuid default null)
returns table (
  product_id uuid,
  orders integer,
  units_ordered numeric,
  units_delivered numeric,
  units_returned numeric,
  revenue_base numeric,
  cogs_base numeric
)
language sql
stable
security invoker
set search_path = public
as $$
  select oi.product_id,
         count(distinct oi.order_id)::int,
         sum(oi.quantity),
         coalesce(sum(oi.quantity) filter (where o.status = 'delivered'), 0),
         coalesce(sum(oi.quantity) filter (where o.status = 'returned'), 0),
         round(coalesce(sum(oi.line_total * o.fx_to_base) filter (where o.status = 'delivered'), 0), 2),
         round(coalesce(sum(oi.quantity * oi.unit_cost_base) filter (where o.status = 'delivered'), 0), 2)
  from order_items oi
  join orders o on o.id = oi.order_id
  join organizations org on org.id = o.organization_id
  where o.organization_id = p_org
    and o.ordered_at >= (p_from::timestamp at time zone org.timezone)
    and o.ordered_at <  ((p_to + 1)::timestamp at time zone org.timezone)
    and (p_market is null or o.market_id = p_market)
  group by oi.product_id;
$$;

revoke execute on function public.get_carrier_metrics(uuid, date, date, uuid) from anon, public;
revoke execute on function public.get_product_metrics(uuid, date, date, uuid) from anon, public;
grant execute on function public.get_carrier_metrics(uuid, date, date, uuid) to authenticated, service_role;
grant execute on function public.get_product_metrics(uuid, date, date, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Import depuis l'application : les owners / admins peuvent écrire la trace
-- brute et l'historique de synchronisation de leur organisation (import CSV).
-- ---------------------------------------------------------------------------
drop policy if exists raw_records_admin_insert on public.raw_records;
drop policy if exists raw_records_admin_update on public.raw_records;
drop policy if exists sync_runs_admin_insert on public.sync_runs;
drop policy if exists sync_runs_admin_update on public.sync_runs;

create policy raw_records_admin_insert on public.raw_records
  for insert to authenticated with check (private.is_admin(organization_id));
create policy raw_records_admin_update on public.raw_records
  for update to authenticated using (private.is_admin(organization_id)) with check (private.is_admin(organization_id));
create policy sync_runs_admin_insert on public.sync_runs
  for insert to authenticated with check (private.is_admin(organization_id));
create policy sync_runs_admin_update on public.sync_runs
  for update to authenticated using (private.is_admin(organization_id)) with check (private.is_admin(organization_id));


-- >>>>>>>>>>>>>>>> seed/demo_profiles.sql
-- =============================================================================
-- Données de démonstration — profils d'entreprises fictives
-- -----------------------------------------------------------------------------
-- Trois modèles économiques volontairement différents, pour montrer que le
-- schéma est générique :
--   ecommerce_cod : e-commerce avec paiement à la livraison, 4 pays d'Afrique,
--                   transporteurs qui encaissent puis reversent (cash en transit)
--   retail        : enseigne de décoration, 4 magasins + vente en ligne, carte
--   b2b           : distributeur industriel, commerciaux, factures à 30 jours
-- Tous les noms (entreprises, clients, transporteurs) sont fictifs.
-- Montants de référence (prix, coûts, CPL, charges) exprimés en devise de base.
-- =============================================================================

create or replace function private.demo_profile(p_profile text)
returns jsonb
language sql
immutable
as $$
  select case p_profile

  -- ---------------------------------------------------------------------------
  when 'ecommerce_cod' then $json$
  {
    "org": { "name": "Maison Baobab", "slug": "maison-baobab", "industry": "ecommerce",
             "base_currency": "EUR", "timezone": "Africa/Abidjan", "locale": "fr",
             "brand_color": "#C2410C", "order_prefix": "MB-", "warehouse_label": "Entrepôt",
             "bank_name": "Banque principale (EUR)", "opening_cash": 45000,
             "settings": { "daily_delivered_target": 50, "business_model": "cash_on_delivery" } },
    "volume": { "base": 62, "growth": 0.45, "weekend": 1.1, "december": 1.25, "open_hour": 7, "close_hour": 23 },
    "funnel": { "confirm": 0.66, "ship": 0.93, "deliver": 0.74, "confirm_hours": 30,
                "ship_delay_min": 0.3, "ship_delay_max": 2, "delivery_days_min": 1, "delivery_days_max": 5 },
    "lines": { "min": 1, "max": 1 }, "qty": { "min": 1, "max": 2, "skew": 2 },
    "price_rounding": "whole", "vat_included": 0, "customers": 9000,
    "return_reasons": ["refused", "unreachable", "unreachable", "changed_mind", "damaged"],
    "remittance_lag_days": 9, "card_fee_pct": 0, "lead_time_days": 21, "freight_per_po": 450, "safety_stock": 25,
    "markets": [
      { "code": "SN", "name": "Sénégal",       "country": "SN", "currency": "XOF", "fx": 0.0015245, "pegged": true,
        "weight": 34, "confirm_mod": 1.02, "deliver_mod": 1.03, "delivery_cost": 2500,
        "cities": ["Dakar", "Pikine", "Thiès", "Rufisque", "Saint-Louis", "Mbour"] },
      { "code": "CI", "name": "Côte d'Ivoire", "country": "CI", "currency": "XOF", "fx": 0.0015245, "pegged": true,
        "weight": 30, "confirm_mod": 1.0, "deliver_mod": 0.98, "delivery_cost": 2800,
        "cities": ["Abidjan", "Bouaké", "Yamoussoukro", "San-Pédro", "Daloa"] },
      { "code": "CM", "name": "Cameroun",      "country": "CM", "currency": "XAF", "fx": 0.0015245, "pegged": true,
        "weight": 21, "confirm_mod": 0.97, "deliver_mod": 0.95, "delivery_cost": 3000,
        "cities": ["Douala", "Yaoundé", "Bafoussam", "Garoua", "Kribi"] },
      { "code": "MA", "name": "Maroc",         "country": "MA", "currency": "MAD", "fx": 0.0925,
        "weight": 15, "confirm_mod": 0.92, "deliver_mod": 0.80, "delivery_cost": 35,
        "cities": ["Casablanca", "Rabat", "Marrakech", "Fès", "Tanger", "Agadir"] }
    ],
    "carriers": [
      { "name": "Rapide Express",  "kind": "external", "collects_cash": true, "markets": ["SN", "CI"] },
      { "name": "Teranga Colis",   "kind": "external", "collects_cash": true, "markets": ["SN"] },
      { "name": "Kola Logistique", "kind": "external", "collects_cash": true, "markets": ["CM", "CI"] },
      { "name": "Atlas Livraison", "kind": "external", "collects_cash": true, "markets": ["MA"] }
    ],
    "channels": [
      { "name": "Meta Ads",        "type": "paid_ads",  "weight": 48, "cpl": 3.2,
        "fulfillment": "delivery", "payment_method": "cash_on_delivery", "timing": "on_delivery", "leads_per_order": 1.12 },
      { "name": "TikTok Ads",      "type": "paid_ads",  "weight": 22, "cpl": 2.6, "confirm_mod": 0.9, "deliver_mod": 0.95,
        "fulfillment": "delivery", "payment_method": "cash_on_delivery", "timing": "on_delivery", "leads_per_order": 1.2 },
      { "name": "Réseau d'affiliés", "type": "affiliate", "weight": 20, "commission_type": "fixed", "commission_value": 3.5,
        "confirm_mod": 0.85, "deliver_mod": 0.92,
        "fulfillment": "delivery", "payment_method": "cash_on_delivery", "timing": "on_delivery" },
      { "name": "WhatsApp & bouche-à-oreille", "type": "organic", "weight": 10, "confirm_mod": 1.15, "deliver_mod": 1.08,
        "fulfillment": "delivery", "payment_method": "cash_on_delivery", "timing": "on_delivery" }
    ],
    "products": [
      { "sku": "MB-SER-01", "name": "Sérum éclat vitamine C",        "category": "Beauté",       "price": 19, "cost": 4.2,  "weight": 3 },
      { "sku": "MB-BRS-02", "name": "Brosse lissante chauffante",    "category": "Beauté",       "price": 29, "cost": 7.5,  "weight": 2.5 },
      { "sku": "MB-MAS-03", "name": "Masseur cervical électrique",   "category": "Bien-être",    "price": 35, "cost": 9.8,  "weight": 2, "tight": true },
      { "sku": "MB-LMP-04", "name": "Lampe solaire LED extérieure",  "category": "Maison",       "price": 24, "cost": 5.1,  "weight": 1.5 },
      { "sku": "MB-MIX-05", "name": "Mini blender portable",         "category": "Cuisine",      "price": 27, "cost": 6.4,  "weight": 2 },
      { "sku": "MB-CEI-06", "name": "Ceinture de maintien lombaire", "category": "Santé",        "price": 22, "cost": 4.9,  "weight": 1.2 },
      { "sku": "MB-MON-07", "name": "Montre connectée sport",        "category": "Électronique", "price": 39, "cost": 12.5, "weight": 1.5, "tight": true },
      { "sku": "MB-TAP-08", "name": "Tapis de prière molletonné",    "category": "Maison",       "price": 18, "cost": 3.6,  "weight": 1 }
    ],
    "suppliers": [
      { "name": "Guangzhou Bright Trading", "country": "CN", "lead_time_days": 25 },
      { "name": "Shenzhen Daily Goods",     "country": "CN", "lead_time_days": 21 }
    ],
    "expenses": [
      { "category": "salaries",         "description": "Salaires équipe (siège)",    "amount": 4800 },
      { "category": "customer_service", "description": "Centre d'appels confirmation", "amount": 2200 },
      { "category": "rent",             "description": "Bureaux Abidjan",             "amount": 900 },
      { "category": "software",         "description": "Outils SaaS",                  "amount": 420 },
      { "category": "fees",             "description": "Frais bancaires",              "amount": 180 }
    ],
    "targets": { "orders_delivered": 50, "delivery_rate": 70, "confirmation_rate": 65, "contribution_margin_month": 15000 },
    "alerts": { "cash_in_transit_max": 9000 },
    "first_names": ["Aminata", "Moussa", "Fatou", "Ibrahima", "Awa", "Cheikh", "Mariama", "Ousmane", "Aïssatou", "Mamadou",
                    "Kadiatou", "Abdoulaye", "Ndeye", "Serge", "Christelle", "Yao", "Adjoa", "Koffi", "Brice", "Grâce",
                    "Youssef", "Salma", "Hamza", "Imane", "Rokhaya", "Landry"],
    "last_names":  ["Diop", "Ndiaye", "Fall", "Sow", "Ba", "Traoré", "Koné", "Kouassi", "N'Guessan", "Mbarga",
                    "Fotso", "Nkoulou", "Benali", "El Idrissi", "Alaoui", "Cissé", "Diallo", "Camara", "Bamba", "Tchami"],
    "integrations": [
      { "provider": "csv_import",  "name": "Import CSV commandes" },
      { "provider": "meta_ads",    "name": "Meta Ads" },
      { "provider": "carrier_api", "name": "API Rapide Express",
        "mappings": [ ["Nouvelle", "pending", null, false], ["Injoignable", null, null, true], ["Confirmée", "confirmed", null, false],
                      ["En livraison", "shipped", null, false], ["Livrée", "delivered", "paid", false],
                      ["Retournée", "returned", null, false], ["Annulée", "cancelled", null, false] ] }
    ]
  }
  $json$::jsonb

  -- ---------------------------------------------------------------------------
  when 'retail' then $json$
  {
    "org": { "name": "Atelier Lumen", "slug": "atelier-lumen", "industry": "retail",
             "base_currency": "EUR", "timezone": "Europe/Paris", "locale": "fr",
             "brand_color": "#4F46E5", "order_prefix": "AL-", "warehouse_label": "Réserve",
             "bank_name": "Compte courant (EUR)", "opening_cash": 250000,
             "settings": { "daily_delivered_target": 70, "business_model": "omnichannel_retail" } },
    "volume": { "base": 46, "growth": 0.2, "weekend": 1.6, "december": 1.8, "open_hour": 10, "close_hour": 20 },
    "funnel": { "confirm": 0.985, "ship": 0.99, "deliver": 0.965, "confirm_hours": 2,
                "ship_delay_min": 0.2, "ship_delay_max": 1.5, "delivery_days_min": 1, "delivery_days_max": 3 },
    "lines": { "min": 1, "max": 3 }, "qty": { "min": 1, "max": 2, "skew": 3 },
    "price_rounding": "psych", "vat_included": 0.2, "customers": 14000,
    "return_reasons": ["changed_mind", "not_as_described", "damaged", "wrong_item"],
    "remittance_lag_days": 2, "card_fee_pct": 1.4, "lead_time_days": 30, "freight_per_po": 900, "safety_stock": 8,
    "markets": [
      { "code": "PAR", "name": "Paris Marais",     "country": "FR", "currency": "EUR", "fx": 1, "weight": 36,
        "delivery_cost": 6.9,  "cities": ["Paris", "Montreuil", "Vincennes", "Boulogne-Billancourt"] },
      { "code": "LYO", "name": "Lyon Confluence",  "country": "FR", "currency": "EUR", "fx": 1, "weight": 24,
        "delivery_cost": 6.9,  "cities": ["Lyon", "Villeurbanne", "Caluire-et-Cuire"] },
      { "code": "BRU", "name": "Bruxelles Ixelles", "country": "BE", "currency": "EUR", "fx": 1, "weight": 20,
        "delivery_cost": 8.5,  "cities": ["Bruxelles", "Ixelles", "Uccle", "Etterbeek"] },
      { "code": "GVA", "name": "Genève Plainpalais", "country": "CH", "currency": "CHF", "fx": 1.065, "weight": 20,
        "delivery_cost": 12,   "cities": ["Genève", "Carouge", "Lancy", "Nyon"] }
    ],
    "carriers": [
      { "name": "Colis Hexa",   "kind": "external", "collects_cash": false, "markets": ["PAR", "LYO", "BRU"] },
      { "name": "Helvetia Post", "kind": "postal",  "collects_cash": false, "markets": ["GVA"] }
    ],
    "channels": [
      { "name": "Magasins",          "type": "retail_store", "weight": 62,
        "fulfillment": "in_store", "payment_method": "card", "timing": "on_order" },
      { "name": "Boutique en ligne", "type": "organic",      "weight": 20, "shipping_fee": 4.9,
        "fulfillment": "delivery", "payment_method": "card", "timing": "on_order" },
      { "name": "Google Ads",        "type": "paid_ads",     "weight": 12, "cpl": 6.5, "shipping_fee": 4.9, "leads_per_order": 1.0,
        "fulfillment": "delivery", "payment_method": "card", "timing": "on_order" },
      { "name": "Instagram",         "type": "social",       "weight": 6,  "cpl": 4.2, "shipping_fee": 4.9, "leads_per_order": 1.0,
        "deliver_mod": 0.99, "fulfillment": "delivery", "payment_method": "card", "timing": "on_order" }
    ],
    "products": [
      { "sku": "AL-SUS-01", "name": "Suspension en rotin Ø45",  "category": "Luminaires", "price": 89,  "cost": 31, "weight": 1.2 },
      { "sku": "AL-LAM-02", "name": "Lampe à poser céramique",  "category": "Luminaires", "price": 59,  "cost": 19, "weight": 2 },
      { "sku": "AL-COU-03", "name": "Coussin lin lavé",         "category": "Textile",    "price": 29,  "cost": 8.5, "weight": 3 },
      { "sku": "AL-PLA-04", "name": "Plaid en laine mérinos",   "category": "Textile",    "price": 79,  "cost": 27, "weight": 1.5, "tight": true },
      { "sku": "AL-VAS-05", "name": "Vase en grès émaillé",     "category": "Déco",       "price": 35,  "cost": 10, "weight": 2.5 },
      { "sku": "AL-BOU-06", "name": "Bougie parfumée figue",    "category": "Déco",       "price": 24,  "cost": 5.5, "weight": 3.5 },
      { "sku": "AL-MIR-07", "name": "Miroir arche laiton",      "category": "Mobilier",   "price": 149, "cost": 58, "weight": 0.6 },
      { "sku": "AL-TAB-08", "name": "Table d'appoint chêne",    "category": "Mobilier",   "price": 179, "cost": 72, "weight": 0.5, "tight": true },
      { "sku": "AL-GUI-09", "name": "Guirlande lumineuse coton", "category": "Luminaires", "price": 32,  "cost": 9,  "weight": 1.8 }
    ],
    "suppliers": [
      { "name": "Ateliers du Portugal Lda", "country": "PT", "lead_time_days": 30 },
      { "name": "Nordic Craft AB",          "country": "SE", "lead_time_days": 21 }
    ],
    "expenses": [
      { "category": "salaries",  "description": "Salaires (4 magasins + siège)", "amount": 39000 },
      { "category": "rent",      "description": "Loyer magasin", "amount": 4200, "market": "PAR" },
      { "category": "rent",      "description": "Loyer magasin", "amount": 3100, "market": "LYO" },
      { "category": "rent",      "description": "Loyer magasin", "amount": 2800, "market": "BRU" },
      { "category": "rent",      "description": "Loyer magasin", "amount": 5200, "market": "GVA" },
      { "category": "utilities", "description": "Énergie & charges", "amount": 1600 },
      { "category": "software",  "description": "Caisse, e-commerce, SaaS", "amount": 950 }
    ],
    "targets": { "orders_delivered": 70, "delivery_rate": 95, "confirmation_rate": 97, "contribution_margin_month": 90000 },
    "alerts": { "cash_in_transit_max": 40000 },
    "first_names": ["Camille", "Léa", "Hugo", "Lucas", "Chloé", "Louis", "Emma", "Jules", "Manon", "Nathan",
                    "Sarah", "Thomas", "Julie", "Antoine", "Inès", "Maxime", "Élise", "Noah", "Zoé", "Arthur"],
    "last_names":  ["Martin", "Bernard", "Dubois", "Thomas", "Robert", "Richard", "Petit", "Durand", "Leroy", "Moreau",
                    "Simon", "Laurent", "Lefebvre", "Michel", "Garcia", "Peeters", "Janssens", "Müller", "Favre", "Rochat"],
    "integrations": [
      { "provider": "shopify",    "name": "Boutique en ligne (Shopify)" },
      { "provider": "google_ads", "name": "Google Ads" },
      { "provider": "csv_import", "name": "Export caisse magasins (CSV)" }
    ]
  }
  $json$::jsonb

  -- ---------------------------------------------------------------------------
  when 'b2b' then $json$
  {
    "org": { "name": "NordTrade Supply", "slug": "nordtrade-supply", "industry": "wholesale",
             "base_currency": "USD", "timezone": "America/Toronto", "locale": "en",
             "brand_color": "#0F766E", "order_prefix": "NT-", "warehouse_label": "Warehouse",
             "bank_name": "Operating account (USD)", "opening_cash": 1200000,
             "settings": { "daily_delivered_target": 10, "business_model": "b2b_wholesale" } },
    "volume": { "base": 11, "growth": 0.3, "weekend": 0, "december": 0.75, "open_hour": 8, "close_hour": 18 },
    "funnel": { "confirm": 0.9, "ship": 0.98, "deliver": 0.985, "confirm_hours": 24,
                "ship_delay_min": 1, "ship_delay_max": 3, "delivery_days_min": 2, "delivery_days_max": 6 },
    "lines": { "min": 2, "max": 6 }, "qty": { "min": 5, "max": 60, "skew": 2 },
    "price_rounding": "cent", "vat_included": 0, "customers": 420,
    "return_reasons": ["damaged", "wrong_item", "not_as_described"],
    "remittance_lag_days": 0, "card_fee_pct": 0, "lead_time_days": 18, "freight_per_po": 2800, "safety_stock": 120,
    "terms_days": 30,
    "markets": [
      { "code": "ON", "name": "Ontario",          "country": "CA", "currency": "CAD", "fx": 0.73, "weight": 45,
        "delivery_cost": 65, "cities": ["Toronto", "Mississauga", "Hamilton", "Ottawa", "London"] },
      { "code": "QC", "name": "Québec",           "country": "CA", "currency": "CAD", "fx": 0.73, "weight": 25,
        "delivery_cost": 70, "cities": ["Montréal", "Laval", "Québec", "Gatineau", "Sherbrooke"] },
      { "code": "NE", "name": "US Northeast",     "country": "US", "currency": "USD", "fx": 1, "weight": 30,
        "delivery_cost": 85, "cities": ["Buffalo", "Boston", "Albany", "Rochester", "Hartford"] }
    ],
    "carriers": [
      { "name": "Great Lakes Freight", "kind": "external",       "collects_cash": false, "markets": ["ON", "QC", "NE"] },
      { "name": "Own fleet",           "kind": "internal_fleet", "collects_cash": false, "markets": ["ON"] }
    ],
    "channels": [
      { "name": "Field sales team",     "type": "direct_sales", "weight": 55, "commission_type": "percent", "commission_value": 3,
        "fulfillment": "delivery", "payment_method": "invoice", "timing": "net_terms" },
      { "name": "Trade shows",          "type": "other",        "weight": 12, "daily_spend": 260, "confirm_mod": 0.95,
        "fulfillment": "delivery", "payment_method": "invoice", "timing": "net_terms" },
      { "name": "LinkedIn Ads",         "type": "paid_ads",     "weight": 13, "daily_spend": 140, "leads_per_order": 4, "confirm_mod": 0.9,
        "fulfillment": "delivery", "payment_method": "invoice", "timing": "net_terms" },
      { "name": "Partner distributors", "type": "referral",     "weight": 20, "commission_type": "percent", "commission_value": 5,
        "fulfillment": "delivery", "payment_method": "invoice", "timing": "net_terms" }
    ],
    "products": [
      { "sku": "NT-GLV-100", "name": "Nitrile gloves (box of 100)",     "category": "Safety",      "price": 9.5,  "cost": 5.1,  "weight": 3 },
      { "sku": "NT-HHT-210", "name": "Hard hat, ANSI class E",          "category": "Safety",      "price": 18,   "cost": 8.6,  "weight": 1.5 },
      { "sku": "NT-FAS-330", "name": "Stainless fastener kit",          "category": "Hardware",    "price": 42,   "cost": 20,   "weight": 1.5 },
      { "sku": "NT-CBL-440", "name": "Industrial cable 12AWG (100 ft)", "category": "Electrical",  "price": 64,   "cost": 33,   "weight": 1, "tight": true },
      { "sku": "NT-LED-550", "name": "LED high-bay fixture 150W",       "category": "Electrical",  "price": 118,  "cost": 62,   "weight": 0.8 },
      { "sku": "NT-ABS-660", "name": "Absorbent pads (pack of 50)",     "category": "Maintenance", "price": 36,   "cost": 16.5,   "weight": 1.2 },
      { "sku": "NT-TAP-770", "name": "Industrial duct tape (case)",     "category": "Maintenance", "price": 54,   "cost": 26,   "weight": 1.3 },
      { "sku": "NT-VES-880", "name": "Hi-vis safety vest",              "category": "Safety",      "price": 7.5,  "cost": 3.4,  "weight": 2 }
    ],
    "suppliers": [
      { "name": "Midwest Industrial Mfg", "country": "US", "lead_time_days": 14 },
      { "name": "Pacific Rim Components", "country": "TW", "lead_time_days": 35 }
    ],
    "expenses": [
      { "category": "salaries",  "description": "Payroll",                 "amount": 98000 },
      { "category": "rent",      "description": "Warehouse lease",         "amount": 22000, "market": "ON" },
      { "category": "utilities", "description": "Warehouse utilities",     "amount": 4200,  "market": "ON" },
      { "category": "software",  "description": "ERP & CRM licences",      "amount": 3100 },
      { "category": "fees",      "description": "Insurance",               "amount": 2600 }
    ],
    "targets": { "orders_delivered": 10, "delivery_rate": 97, "confirmation_rate": 88, "contribution_margin_month": 220000 },
    "alerts": { "receivables_overdue_max": 150000 },
    "business_prefixes": ["Northwind", "Maple", "Harbor", "Summit", "Pioneer", "Granite", "Lakeshore", "Evergreen",
                          "Bluewater", "Ironwood", "Cedar", "Atlas", "Beacon", "Frontier", "Keystone", "Riverside"],
    "business_suffixes": ["Manufacturing", "Industries", "Building Supply", "Facilities", "Contractors", "Equipment",
                          "Logistics", "Hardware", "Fabrication", "Services"],
    "integrations": [
      { "provider": "csv_import", "name": "ERP export (CSV)" },
      { "provider": "custom",     "name": "LinkedIn Ads (API)" },
      { "provider": "webhook",    "name": "Quote-to-order webhook" }
    ]
  }
  $json$::jsonb

  end;
$$;


-- >>>>>>>>>>>>>>>> seed/demo_generator.sql
-- =============================================================================
-- Générateur de données de démonstration
-- -----------------------------------------------------------------------------
-- private.seed_demo_organization(profil, jours, graine) crée (ou recrée) une
-- organisation fictive complète à partir d'un profil (demo_profiles.sql) :
-- référentiels, commandes avec funnel réaliste, expéditions, retours, dépenses
-- marketing, stock, trésorerie, objectifs, règles d'alerte et intégrations.
-- Génération ensembliste (generate_series + tables temporaires) : quelques
-- secondes pour un an de données. Déterministe pour une graine donnée.
--
-- Usage (éditeur SQL Supabase, rôle postgres) :
--   select private.seed_demo_all();                    -- les 3 entreprises
--   select private.seed_demo_organization('retail');   -- une seule
--   select private.grant_demo_access('moi@exemple.com', 'owner');
-- =============================================================================

-- Arrondi « commercial » d'un prix converti en devise locale.
create or replace function private.demo_round_price(x numeric, decimals integer, mode text)
returns numeric
language sql
immutable
as $$
  select case
    when x is null then null
    when decimals = 0 then greatest(100, round(x / 100) * 100)
    when mode = 'psych' then greatest(0.9, ceil(x) - 0.10)
    when mode = 'whole' then greatest(1, round(x))
    else round(x, 2)
  end;
$$;

create or replace function private.seed_demo_organization(
  p_profile text,
  p_days    integer          default 365,
  p_seed    double precision default 0.42
)
returns uuid
language plpgsql
set search_path = public, private
as $$
declare
  c        jsonb := private.demo_profile(p_profile);
  f        jsonb;
  v_org    uuid;
  v_tz     text;
  v_base   char(3);
  v_start  date := current_date - (p_days - 1);
  v_bank   uuid;
  v_terms  integer;
  v_vat    numeric;
begin
  if c is null then
    raise exception 'Unknown demo profile: %', p_profile;
  end if;

  f       := c -> 'funnel';
  v_tz    := c -> 'org' ->> 'timezone';
  v_base  := c -> 'org' ->> 'base_currency';
  v_terms := coalesce((c ->> 'terms_days')::int, 30);
  v_vat   := coalesce((c ->> 'vat_included')::numeric, 0);

  perform setseed(p_seed);

  drop table if exists s_markets, s_channels, s_products, s_carriers, s_cm, s_wh, s_campaigns,
    s_customers, s_cust_count, s_orders, s_final, s_lines, s_items, s_sales_daily, s_ret_daily, s_inb, s_inb_hdr;

  -- ---------------------------------------------------------------------------
  -- Organisation (recréée si elle existe déjà)
  -- ---------------------------------------------------------------------------
  delete from organizations where slug = c -> 'org' ->> 'slug';

  insert into organizations (name, slug, industry, base_currency, timezone, default_locale, brand_color, settings, is_demo)
  values (
    c -> 'org' ->> 'name', c -> 'org' ->> 'slug', c -> 'org' ->> 'industry', v_base, v_tz,
    c -> 'org' ->> 'locale', c -> 'org' ->> 'brand_color', c -> 'org' -> 'settings', true
  )
  returning id into v_org;

  -- ---------------------------------------------------------------------------
  -- Marchés + taux de change mensuels
  -- ---------------------------------------------------------------------------
  create temp table s_markets as
  with raw as (
    select e.ord, e.v,
           (e.v ->> 'weight')::numeric as w
    from jsonb_array_elements(c -> 'markets') with ordinality e(v, ord)
  ), cum as (
    select raw.*,
           (sum(w) over (order by ord) - w) / sum(w) over () as lo,
           w / sum(w) over () as share
    from raw
  )
  select gen_random_uuid()                                as id,
         ord,
         v ->> 'code'                                     as code,
         v ->> 'name'                                     as name,
         v ->> 'country'                                  as country,
         (v ->> 'currency')::char(3)                      as currency,
         cur.decimals                                     as decimals,
         (v ->> 'fx')::numeric                            as fx,
         coalesce((v ->> 'pegged')::boolean, false)       as pegged,
         coalesce((v ->> 'confirm_mod')::numeric, 1)      as confirm_mod,
         coalesce((v ->> 'deliver_mod')::numeric, 1)      as deliver_mod,
         (v ->> 'delivery_cost')::numeric                 as delivery_cost,
         v -> 'cities'                                    as cities,
         share,
         lo,
         lead(lo, 1, 2.0) over (order by ord)             as hi
  from cum
  join currencies cur on cur.code = (v ->> 'currency');

  insert into markets (id, organization_id, code, name, country_code, currency_code, default_delivery_cost)
  select id, v_org, code, name, country, currency, delivery_cost from s_markets;

  insert into fx_rates (organization_id, currency_code, rate_date, rate_to_base, source)
  select v_org, x.currency, mo::date,
         round(x.fx * case when x.pegged then 1 else (1 + (random() - 0.5) * 0.05)::numeric end, 10),
         'demo'
  from (select distinct currency, fx, pegged from s_markets where currency <> v_base) x
  cross join generate_series(date_trunc('month', v_start), date_trunc('month', current_date), interval '1 month') mo;

  -- ---------------------------------------------------------------------------
  -- Entrepôts, transporteurs, canaux, campagnes
  -- ---------------------------------------------------------------------------
  create temp table s_wh as
  select gen_random_uuid() as id, m.id as market_id, 'WH-' || m.code as code,
         (c -> 'org' ->> 'warehouse_label') || ' ' || m.name as name,
         m.cities ->> 0 as city
  from s_markets m;

  insert into warehouses (id, organization_id, market_id, code, name, city)
  select id, v_org, market_id, code, name, city from s_wh;

  create temp table s_carriers as
  select gen_random_uuid() as id, e.v ->> 'name' as name, e.v ->> 'kind' as kind,
         (e.v ->> 'collects_cash')::boolean as collects_cash, e.v -> 'markets' as market_codes
  from jsonb_array_elements(c -> 'carriers') e(v);

  insert into carriers (id, organization_id, name, kind, collects_cash)
  select id, v_org, name, kind, collects_cash from s_carriers;

  create temp table s_cm as
  select ca.id as carrier_id, m.id as market_id, ca.collects_cash,
         row_number() over (partition by m.id order by ca.name) as rn,
         count(*) over (partition by m.id) as cnt
  from s_carriers ca
  cross join lateral jsonb_array_elements_text(ca.market_codes) mc(code)
  join s_markets m on m.code = mc.code;

  insert into carrier_markets (carrier_id, market_id, organization_id, delivery_fee, return_fee)
  select cm.carrier_id, cm.market_id, v_org, m.delivery_cost, round(m.delivery_cost * 0.5, m.decimals)
  from s_cm cm join s_markets m on m.id = cm.market_id;

  create temp table s_channels as
  with raw as (
    select e.ord, e.v, (e.v ->> 'weight')::numeric as w
    from jsonb_array_elements(c -> 'channels') with ordinality e(v, ord)
  ), cum as (
    select raw.*, (sum(w) over (order by ord) - w) / sum(w) over () as lo from raw
  )
  select gen_random_uuid()                                     as id,
         v ->> 'name'                                          as name,
         v ->> 'type'                                          as type,
         coalesce(v ->> 'commission_type', 'none')             as commission_type,
         coalesce((v ->> 'commission_value')::numeric, 0)      as commission_value,
         coalesce((v ->> 'cpl')::numeric, 0)                   as cpl,
         coalesce((v ->> 'daily_spend')::numeric, 0)           as daily_spend,
         coalesce((v ->> 'leads_per_order')::numeric, 1)       as leads_per_order,
         coalesce((v ->> 'shipping_fee')::numeric, 0)          as shipping_fee,
         coalesce((v ->> 'confirm_mod')::numeric, 1)           as confirm_mod,
         coalesce((v ->> 'deliver_mod')::numeric, 1)           as deliver_mod,
         v ->> 'fulfillment'                                   as fulfillment,
         v ->> 'payment_method'                                as payment_method,
         v ->> 'timing'                                        as timing,
         lo,
         lead(lo, 1, 2.0) over (order by ord)                  as hi
  from cum;

  insert into channels (id, organization_id, name, type, commission_type, commission_value)
  select id, v_org, name, type, commission_type, commission_value from s_channels;

  create temp table s_campaigns as
  select gen_random_uuid() as id, ch.id as channel_id, m.id as market_id,
         ch.name || ' · ' || m.name || ' · Always-on' as name
  from s_channels ch cross join s_markets m
  where ch.cpl > 0 or ch.daily_spend > 0;

  insert into campaigns (id, organization_id, channel_id, market_id, external_id, name, status, started_on)
  select id, v_org, channel_id, market_id, 'demo-' || left(id::text, 8), name, 'active', v_start
  from s_campaigns;

  -- ---------------------------------------------------------------------------
  -- Produits, coûts historisés, fournisseurs, paramètres de stock
  -- ---------------------------------------------------------------------------
  create temp table s_products as
  with raw as (
    select e.ord, e.v, (e.v ->> 'weight')::numeric as w
    from jsonb_array_elements(c -> 'products') with ordinality e(v, ord)
  ), cum as (
    select raw.*, (sum(w) over (order by ord) - w) / sum(w) over () as lo from raw
  )
  select gen_random_uuid() as id, v ->> 'sku' as sku, v ->> 'name' as name, v ->> 'category' as category,
         (v ->> 'price')::numeric as price, (v ->> 'cost')::numeric as cost,
         coalesce((v ->> 'tight')::boolean, false) as tight,
         lo, lead(lo, 1, 2.0) over (order by ord) as hi
  from cum;

  insert into products (id, organization_id, sku, name, category, list_price)
  select id, v_org, sku, name, category, price from s_products;

  -- Coût initial puis hausse fournisseur de 6 % à mi-période (historisation)
  insert into product_costs (organization_id, product_id, unit_cost, currency_code, valid_from)
  select v_org, id, cost, v_base, v_start from s_products
  union all
  select v_org, id, round(cost * 1.06, 2), v_base, v_start + p_days / 2 from s_products;

  insert into suppliers (organization_id, name, country_code, lead_time_days)
  select v_org, e.v ->> 'name', e.v ->> 'country', (e.v ->> 'lead_time_days')::int
  from jsonb_array_elements(c -> 'suppliers') e(v);

  insert into inventory_settings (organization_id, product_id, warehouse_id, safety_stock, lead_time_days)
  select v_org, p.id, w.id, (c ->> 'safety_stock')::numeric, (c ->> 'lead_time_days')::int
  from s_products p cross join s_wh w;

  -- ---------------------------------------------------------------------------
  -- Clients
  -- ---------------------------------------------------------------------------
  create temp table s_customers as
  select gen_random_uuid() as id, m.id as market_id, m.country, m.cities,
         row_number() over (partition by m.id order by g) as rn,
         random() as r1, random() as r2, random() as r3, random() as r4
  from s_markets m
  cross join lateral generate_series(1, greatest(1, ceil((c ->> 'customers')::numeric * m.share))::int) g;

  insert into customers (id, organization_id, market_id, external_id, type, name, email, phone, city, country_code)
  select cu.id, v_org, cu.market_id, 'CUST-' || lpad(row_number() over (order by cu.market_id, cu.rn)::text, 6, '0'),
         case when c ? 'business_prefixes' then 'business' else 'individual' end,
         case when c ? 'business_prefixes'
              then (c -> 'business_prefixes' ->> floor(cu.r1 * jsonb_array_length(c -> 'business_prefixes'))::int)
                   || ' ' ||
                   (c -> 'business_suffixes' ->> floor(cu.r2 * jsonb_array_length(c -> 'business_suffixes'))::int)
                   || case when cu.rn > 160 then ' ' || (cu.rn % 7 + 2)::text else '' end
              else (c -> 'first_names' ->> floor(cu.r1 * jsonb_array_length(c -> 'first_names'))::int)
                   || ' ' ||
                   (c -> 'last_names' ->> floor(cu.r2 * jsonb_array_length(c -> 'last_names'))::int)
         end,
         case when c ->> 'industry' = 'ecommerce' then null else 'client' || cu.rn || '.' || lower(cu.country) || '@example.com' end,
         '+000 ' || lpad(floor(cu.r3 * 100000000)::text, 8, '0'),
         cu.cities ->> floor(cu.r4 * jsonb_array_length(cu.cities))::int,
         cu.country
  from s_customers cu;

  create temp table s_cust_count as
  select market_id, count(*) as cnt from s_customers group by market_id;

  -- ---------------------------------------------------------------------------
  -- Commandes : volume quotidien (croissance, week-end, saisonnalité, bruit)
  -- ---------------------------------------------------------------------------
  create temp table s_orders as
  with days as (
    select d::date as day, (d::date - v_start) as t_idx
    from generate_series(v_start, current_date, interval '1 day') d
  ), counts as (
    select day,
           greatest(0, round(
             (c -> 'volume' ->> 'base')::numeric
             * (1 + (c -> 'volume' ->> 'growth')::numeric * t_idx / greatest(p_days - 1, 1))
             * case when extract(isodow from day) in (6, 7) then (c -> 'volume' ->> 'weekend')::numeric else 1 end
             * case when extract(month from day) = 12 then (c -> 'volume' ->> 'december')::numeric else 1 end
             * (0.8 + random() * 0.4)::numeric
           ))::int as n
    from days
  )
  select gen_random_uuid() as id,
         ((counts.day::timestamp
           + interval '1 hour' * ((c -> 'volume' ->> 'open_hour')::float8
              + random() * ((c -> 'volume' ->> 'close_hour')::float8 - (c -> 'volume' ->> 'open_hour')::float8)))
          at time zone v_tz) as ordered_at,
         random() as r_market, random() as r_channel, random() as r_customer, random() as r_carrier,
         random() as r_lines,
         random() as r1, random() as r2, random() as r3, random() as r4, random() as r5,
         random() as r6, random() as r7, random() as r8, random() as r9
  from counts
  cross join lateral generate_series(1, counts.n) g;

  delete from s_orders where ordered_at > now();

  -- Simulation du cycle de vie (statut + jalons) selon le profil, le marché et le canal
  create temp table s_final as
  with base as (
    select o.*,
           m.id as market_id, m.currency, m.decimals, m.fx, m.delivery_cost,
           ch.id as channel_id, ch.fulfillment, ch.payment_method, ch.timing,
           ch.commission_type, ch.commission_value, ch.shipping_fee,
           least(0.995, (f ->> 'confirm')::float8 * m.confirm_mod::float8 * ch.confirm_mod::float8) as p_confirm,
           (f ->> 'ship')::float8 as p_ship,
           least(0.995, (f ->> 'deliver')::float8 * m.deliver_mod::float8 * ch.deliver_mod::float8) as p_deliver,
           o.ordered_at + interval '1 hour' * (0.3 + o.r4 * (f ->> 'confirm_hours')::float8) as t_confirm
    from s_orders o
    join s_markets m   on o.r_market  >= m.lo  and o.r_market  < m.hi
    join s_channels ch on o.r_channel >= ch.lo and o.r_channel < ch.hi
  ), t1 as (
    select b.*,
           b.t_confirm + interval '1 day' * ((f ->> 'ship_delay_min')::float8
             + b.r5 * ((f ->> 'ship_delay_max')::float8 - (f ->> 'ship_delay_min')::float8)) as t_ship
    from base b
  ), t2 as (
    select t1.*,
           t1.t_ship + interval '1 day' * ((f ->> 'delivery_days_min')::float8
             + t1.r6 * ((f ->> 'delivery_days_max')::float8 - (f ->> 'delivery_days_min')::float8)) as t_deliver
    from t1
  ), t3 as (
    select t2.*, t2.t_deliver + interval '1 day' * (2 + t2.r7 * 5) as t_return
    from t2
  ), s as (
    select t3.*,
           (case
              when fulfillment = 'in_store' then 'delivered'
              when r1 >= p_confirm then case when ordered_at > now() - interval '2 days' then 'pending' else 'cancelled' end
              when t_confirm > now() then 'pending'
              when r2 >= p_ship then case when t_confirm + interval '1 day' > now() then 'confirmed' else 'cancelled' end
              when t_ship > now() then 'confirmed'
              when t_deliver > now() then 'shipped'
              when r3 < p_deliver then 'delivered'
              when t_return > now() then 'shipped'
              else 'returned'
            end)::order_status as status
    from t3
  )
  select s.*,
         case when fulfillment = 'in_store' then ordered_at
              when status in ('confirmed', 'shipped', 'delivered', 'returned')
                or (status = 'cancelled' and r1 < p_confirm) then t_confirm end              as confirmed_at,
         case when fulfillment <> 'in_store' and status in ('shipped', 'delivered', 'returned')
              then t_ship end                                                               as shipped_at,
         case when status = 'delivered'
              then case when fulfillment = 'in_store' then ordered_at else t_deliver end end as delivered_at,
         case when status = 'returned' then t_return end                                    as returned_at,
         case when status = 'cancelled'
              then case when r1 >= p_confirm
                        then least(now(), ordered_at + interval '1 day' * (1 + r4 * 2))
                        else t_confirm + interval '1 day' end end                           as cancelled_at
  from s;

  -- Lignes de commande
  create temp table s_lines as
  select o.id as order_id, g as line_no, random() as rp, random() as rq
  from s_final o
  cross join lateral generate_series(
    1,
    (c -> 'lines' ->> 'min')::int
      + floor(o.r_lines * ((c -> 'lines' ->> 'max')::int - (c -> 'lines' ->> 'min')::int + 1))::int
  ) g;

  create temp table s_items as
  select distinct on (l.order_id, p.id)
         l.order_id, p.id as product_id,
         ((c -> 'qty' ->> 'min')::int
           + floor(power(l.rq, (c -> 'qty' ->> 'skew')::float8)
                   * ((c -> 'qty' ->> 'max')::int - (c -> 'qty' ->> 'min')::int + 1)))::numeric as quantity,
         private.demo_round_price(p.price / o.fx, o.decimals, c ->> 'price_rounding') as unit_price
  from s_lines l
  join s_final o on o.id = l.order_id
  join s_products p on l.rp >= p.lo and l.rp < p.hi
  order by l.order_id, p.id, l.line_no;

  -- ---------------------------------------------------------------------------
  -- Insertion des commandes (fx_to_base et coûts unitaires : calculés par triggers)
  -- ---------------------------------------------------------------------------
  insert into orders (
    id, organization_id, order_number, market_id, channel_id, campaign_id, customer_id, warehouse_id, carrier_id,
    status, payment_status, payment_method, fulfillment_type, currency_code,
    subtotal, shipping_fee, tax_amount, total_amount, commission_amount,
    ordered_at, confirmed_at, shipped_at, delivered_at, returned_at, cancelled_at, paid_at, payment_due_at,
    first_contact_at, contact_attempts
  )
  select
    o.id, v_org,
    (c -> 'org' ->> 'order_prefix') || lpad(row_number() over (order by o.ordered_at)::text, 6, '0'),
    o.market_id, o.channel_id, cp.id, cu.id, wh.id,
    case when o.fulfillment = 'delivery' then cm.carrier_id end,
    o.status,
    (case o.timing
       when 'on_order' then
         case when o.fulfillment <> 'in_store' and o.status = 'cancelled' and o.r1 >= o.p_confirm then 'unpaid'
              when o.status in ('cancelled', 'returned') then 'refunded'
              else 'paid' end
       when 'on_delivery' then case when o.status = 'delivered' then 'paid' else 'unpaid' end
       else
         case when o.status = 'delivered' and o.r9 >= 0.06
                   and o.delivered_at + interval '1 day' * v_terms * (0.6 + o.r8) <= now()
              then 'paid' else 'unpaid' end
     end)::payment_status,
    o.payment_method, o.fulfillment, o.currency,
    tot.subtotal, tot.shipping_fee,
    case when v_vat > 0 then round((tot.subtotal + tot.shipping_fee) * (1 - 1 / (1 + v_vat)), 2) else 0 end,
    tot.subtotal + tot.shipping_fee,
    case o.commission_type
      when 'fixed'   then round(o.commission_value / o.fx, o.decimals)
      when 'percent' then round(tot.subtotal * o.commission_value / 100, o.decimals)
      else 0 end,
    o.ordered_at, o.confirmed_at, o.shipped_at, o.delivered_at, o.returned_at, o.cancelled_at,
    case o.timing
      when 'on_order' then
        case when o.fulfillment <> 'in_store' and o.status = 'cancelled' and o.r1 >= o.p_confirm then null
             else o.ordered_at end
      when 'on_delivery' then
        case when o.status = 'delivered' then least(now(), o.delivered_at + interval '1 hour' * (o.r8 * 6)) end
      else
        case when o.status = 'delivered' and o.r9 >= 0.06
                  and o.delivered_at + interval '1 day' * v_terms * (0.6 + o.r8) <= now()
             then o.delivered_at + interval '1 day' * v_terms * (0.6 + o.r8) end
    end,
    case when o.timing = 'net_terms' and o.delivered_at is not null
         then o.delivered_at + interval '1 day' * v_terms end,
    case when o.fulfillment = 'delivery'
              and o.ordered_at + interval '1 hour' * (0.1 + o.r4 * (f ->> 'confirm_hours')::float8 * 0.4) <= now()
         then o.ordered_at + interval '1 hour' * (0.1 + o.r4 * (f ->> 'confirm_hours')::float8 * 0.4) end,
    case when o.fulfillment = 'in_store' then 0
         when o.r1 >= o.p_confirm then 1 + floor(o.r5 * 4)::int
         else 1 + floor(o.r5 * 1.6)::int end
  from s_final o
  join (
    select i.order_id, sum(i.quantity * i.unit_price) as subtotal,
           coalesce(max(case when so.fulfillment = 'delivery' and ch.shipping_fee > 0
                    then private.demo_round_price(ch.shipping_fee / so.fx, so.decimals, c ->> 'price_rounding') end), 0) as shipping_fee
    from s_items i
    join s_final so on so.id = i.order_id
    join s_channels ch on ch.id = so.channel_id
    group by i.order_id
  ) tot on tot.order_id = o.id
  left join s_campaigns cp on cp.channel_id = o.channel_id and cp.market_id = o.market_id
  left join s_cust_count cc on cc.market_id = o.market_id
  left join s_customers cu on cu.market_id = o.market_id and cu.rn = 1 + floor(o.r_customer * cc.cnt)
  left join s_wh wh on wh.market_id = o.market_id
  left join (select market_id, max(cnt) as cnt from s_cm group by market_id) cmc on cmc.market_id = o.market_id
  left join s_cm cm on cm.market_id = o.market_id and cm.rn = 1 + floor(o.r_carrier * cmc.cnt);

  insert into order_items (organization_id, order_id, product_id, quantity, unit_price)
  select v_org, i.order_id, i.product_id, i.quantity, i.unit_price from s_items i;

  -- ---------------------------------------------------------------------------
  -- Expéditions et retours
  -- ---------------------------------------------------------------------------
  insert into shipments (organization_id, order_id, carrier_id, tracking_number, status, attempts,
                         shipped_at, delivered_at, cost, currency_code)
  select v_org, o.id, o.carrier_id, upper(substr(md5(o.id::text), 1, 12)),
         case o.status when 'delivered' then 'delivered' when 'returned' then 'returned' else 'in_transit' end,
         case when o.status = 'returned' then 2 + floor(random() * 2)::int else 1 + floor(random() * 1.3)::int end,
         o.shipped_at, o.delivered_at,
         case when o.status in ('delivered', 'returned')
              then round(m.delivery_cost * (0.9 + random() * 0.2)::numeric, m.decimals) end,
         m.currency
  from orders o
  join s_markets m on m.id = o.market_id
  where o.organization_id = v_org and o.shipped_at is not null;

  insert into returns (organization_id, order_id, reason, returned_at, return_cost, refund_amount, currency_code, restocked)
  select v_org, o.id,
         c -> 'return_reasons' ->> floor(random() * jsonb_array_length(c -> 'return_reasons'))::int,
         o.returned_at,
         round(m.delivery_cost * 0.5, m.decimals),
         case when o.payment_status = 'refunded' then o.total_amount else 0 end,
         m.currency,
         random() < 0.85
  from orders o
  join s_markets m on m.id = o.market_id
  where o.organization_id = v_org and o.status = 'returned';

  -- ---------------------------------------------------------------------------
  -- Dépenses marketing quotidiennes (en devise de base)
  -- ---------------------------------------------------------------------------
  insert into marketing_spend (organization_id, channel_id, campaign_id, market_id, spend_date, spend, currency_code,
                               impressions, clicks, leads, conversions)
  select v_org, x.channel_id, x.campaign_id, x.market_id, x.day,
         round(x.spend_raw, 2), v_base,
         round(x.clicks * (35 + random() * 50))::bigint,
         x.clicks::bigint,
         x.leads::bigint,
         x.n::bigint
  from (
    select ch.id as channel_id, cp.id as campaign_id, m.id as market_id, d::date as day,
           coalesce(oc.n, 0) as n,
           (coalesce(oc.n, 0) * ch.cpl + ch.daily_spend * m.share) * (0.85 + random() * 0.3)::numeric as spend_raw,
           round(coalesce(oc.n, 0) * ch.leads_per_order * (0.95 + random() * 0.1)::numeric
                 + case when ch.daily_spend > 0 then 1 + floor(random() * 3) else 0 end) as leads,
           round((coalesce(oc.n, 0) * ch.leads_per_order + case when ch.daily_spend > 0 then 2 else 0 end)
                 * (6 + random() * 10)::numeric) as clicks
    from s_campaigns cp
    join s_channels ch on ch.id = cp.channel_id
    join s_markets m on m.id = cp.market_id
    cross join generate_series(v_start, current_date, interval '1 day') d
    left join (
      select channel_id, market_id, (ordered_at at time zone v_tz)::date as day, count(*) as n
      from orders where organization_id = v_org
      group by 1, 2, 3
    ) oc on oc.channel_id = ch.id and oc.market_id = m.id and oc.day = d::date
  ) x
  where x.spend_raw > 0;

  -- ---------------------------------------------------------------------------
  -- Stock : ventes quotidiennes, réceptions mensuelles, stock initial, en transit
  -- ---------------------------------------------------------------------------
  create temp table s_sales_daily as
  select oi.product_id, o.warehouse_id,
         (coalesce(o.shipped_at, o.delivered_at) at time zone v_tz)::date as d,
         sum(oi.quantity) as q
  from order_items oi
  join orders o on o.id = oi.order_id
  where o.organization_id = v_org
    and (o.shipped_at is not null or (o.fulfillment_type = 'in_store' and o.status = 'delivered'))
  group by 1, 2, 3;

  -- Retours remis en stock (à déduire de la demande nette)
  create temp table s_ret_daily as
  select oi.product_id, o.warehouse_id, (r.returned_at at time zone v_tz)::date as d, sum(oi.quantity) as q
  from returns r
  join orders o on o.id = r.order_id
  join order_items oi on oi.order_id = o.id
  where r.organization_id = v_org and r.restocked and r.returned_at <= now()
  group by 1, 2, 3;

  -- Réception chaque début de mois, dimensionnée sur la demande nette des 30 jours suivants
  create temp table s_inb as
  with months as (
    select mo::date as month,
           greatest(v_start + 2, mo::date + 2) + floor(random() * 3)::int as receive_date
    from generate_series(date_trunc('month', v_start), date_trunc('month', current_date), interval '1 month') mo
  )
  select mo.month, mo.receive_date, w.id as warehouse_id, w.code as wh_code, p.id as product_id, p.cost, p.tight,
         ((select coalesce(sum(sd.q), 0) from s_sales_daily sd
          where sd.product_id = p.id and sd.warehouse_id = w.id
            and sd.d >= mo.receive_date and sd.d < least(mo.receive_date + 30, current_date))
         - (select coalesce(sum(rd.q), 0) from s_ret_daily rd
            where rd.product_id = p.id and rd.warehouse_id = w.id
              and rd.d >= mo.receive_date and rd.d < least(mo.receive_date + 30, current_date))
         ) * 30.0 / greatest(1, least(30, current_date - mo.receive_date)) as demand_30d,
         mo.month = date_trunc('month', current_date)::date as is_last
  from months mo cross join s_wh w cross join s_products p
  where mo.receive_date <= current_date;

  create temp table s_inb_hdr as
  select gen_random_uuid() as id, month, receive_date, warehouse_id, wh_code,
         (select s.id from suppliers s
          where s.organization_id = v_org and h.month is not null
          order by random() limit 1) as supplier_id
  from (select distinct month, receive_date, warehouse_id, wh_code from s_inb) h;

  insert into inbound_shipments (id, organization_id, supplier_id, warehouse_id, reference, status,
                                 ordered_at, shipped_at, expected_at, received_at, freight_cost, currency_code)
  select h.id, v_org, h.supplier_id, h.warehouse_id,
         'PO-' || h.wh_code || '-' || to_char(h.month, 'YYYYMM'), 'received',
         (h.receive_date - (c ->> 'lead_time_days')::int)::timestamp at time zone v_tz,
         (h.receive_date - (c ->> 'lead_time_days')::int / 2)::timestamp at time zone v_tz,
         (h.receive_date::timestamp + interval '9 hours') at time zone v_tz,
         (h.receive_date::timestamp + interval '10 hours') at time zone v_tz,
         (c ->> 'freight_per_po')::numeric * (0.85 + random() * 0.3)::numeric,
         v_base
  from s_inb_hdr h;

  insert into inbound_shipment_items (organization_id, inbound_shipment_id, product_id,
                                      quantity_sent, quantity_received, quantity_damaged, unit_cost)
  select v_org, h.id, i.product_id, x.qty, x.qty - x.dmg, x.dmg, i.cost
  from s_inb i
  join s_inb_hdr h on h.month = i.month and h.warehouse_id = i.warehouse_id
  cross join lateral (
    select ceil(i.demand_30d * case when i.tight and i.is_last then 0.25 else 0.95 + random() * 0.12 end) as qty
  ) q0
  cross join lateral (select q0.qty, floor(q0.qty * random() * 0.02) as dmg) x
  where x.qty > 0;

  -- Stock initial : couvre les premiers jours avant la première réception
  insert into stock_movements (organization_id, product_id, warehouse_id, movement_type, quantity, occurred_at, note)
  select v_org, p.id, w.id, 'initial',
         greatest((c ->> 'safety_stock')::numeric,
                  ceil(coalesce((select sum(sd.q) from s_sales_daily sd
                                 where sd.product_id = p.id and sd.warehouse_id = w.id
                                   and sd.d < v_start + 10), 0) * 1.6) + (c ->> 'safety_stock')::numeric),
         (v_start::timestamp at time zone v_tz) - interval '1 hour',
         'Stock d''ouverture'
  from s_products p cross join s_wh w;

  insert into stock_movements (organization_id, product_id, warehouse_id, movement_type, quantity, occurred_at, inbound_shipment_id)
  select v_org, ii.product_id, ib.warehouse_id, 'inbound', ii.quantity_received, ib.received_at, ib.id
  from inbound_shipment_items ii
  join inbound_shipments ib on ib.id = ii.inbound_shipment_id
  where ib.organization_id = v_org and ii.quantity_received > 0;

  insert into stock_movements (organization_id, product_id, warehouse_id, movement_type, quantity, occurred_at)
  select v_org, sd.product_id, sd.warehouse_id, 'sale', -sd.q,
         (sd.d::timestamp + interval '17 hours') at time zone v_tz
  from s_sales_daily sd where sd.q > 0;

  insert into stock_movements (organization_id, product_id, warehouse_id, movement_type, quantity, occurred_at, order_id)
  select v_org, oi.product_id, o.warehouse_id, 'return', oi.quantity, r.returned_at, o.id
  from returns r
  join orders o on o.id = r.order_id
  join order_items oi on oi.order_id = o.id
  where r.organization_id = v_org and r.restocked and r.returned_at <= now();

  -- Réapprovisionnements en cours (certains produits « tendus » n'en ont volontairement pas)
  with hdr as (
    insert into inbound_shipments (organization_id, supplier_id, warehouse_id, reference, status,
                                   ordered_at, shipped_at, expected_at, freight_cost, currency_code)
    select v_org,
           (select s.id from suppliers s where s.organization_id = v_org and w.id is not null order by random() limit 1),
           w.id, 'PO-' || w.code || '-NEXT', 'in_transit',
           now() - interval '12 days', now() - interval '5 days',
           now() + interval '1 day' * (4 + floor(random() * 10)),
           (c ->> 'freight_per_po')::numeric, v_base
    from s_wh w
    returning id, warehouse_id
  )
  insert into inbound_shipment_items (organization_id, inbound_shipment_id, product_id, quantity_sent, unit_cost)
  select v_org, hdr.id, p.id,
         ceil(greatest((c ->> 'safety_stock')::numeric,
                       coalesce((select sum(sd.q) from s_sales_daily sd
                                 where sd.product_id = p.id and sd.warehouse_id = hdr.warehouse_id
                                   and sd.d >= current_date - 30), 0) * 1.1)),
         p.cost
  from hdr cross join s_products p
  where not p.tight and random() < 0.7;

  -- ---------------------------------------------------------------------------
  -- Trésorerie : comptes et grand livre
  -- ---------------------------------------------------------------------------
  insert into cash_accounts (organization_id, name, type, currency_code)
  values (v_org, c -> 'org' ->> 'bank_name', 'bank', v_base)
  returning id into v_bank;

  -- Portefeuilles des transporteurs qui encaissent le paiement à la livraison
  insert into cash_accounts (organization_id, name, type, currency_code, market_id, carrier_id)
  select v_org, ca.name || ' · ' || m.name, 'carrier_wallet', m.currency, m.id, ca.id
  from s_cm cm
  join s_carriers ca on ca.id = cm.carrier_id
  join s_markets m on m.id = cm.market_id
  where cm.collects_cash;

  -- Compte prestataire de paiement par devise (paiement carte)
  insert into cash_accounts (organization_id, name, type, currency_code)
  select distinct v_org, 'Encaissements carte · ' || m.currency, 'payment_provider', m.currency
  from s_markets m
  where exists (select 1 from s_channels ch where ch.timing = 'on_order');

  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, note)
  values (v_org, v_bank, 'opening_balance', (c -> 'org' ->> 'opening_cash')::numeric, v_base,
          (v_start::timestamp at time zone v_tz) - interval '2 hours', 'Solde d''ouverture');

  -- Encaissements COD (agrégés par jour et portefeuille)
  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, reference)
  select v_org, a.id, 'collection', sum(o.total_amount), a.currency_code,
         ((o.paid_at at time zone v_tz)::date::timestamp + interval '20 hours') at time zone v_tz,
         'COD ' || to_char((o.paid_at at time zone v_tz)::date, 'YYYY-MM-DD')
  from orders o
  join cash_accounts a on a.carrier_id = o.carrier_id and a.market_id = o.market_id and a.type = 'carrier_wallet'
  where o.organization_id = v_org and o.payment_method = 'cash_on_delivery' and o.payment_status = 'paid'
  group by a.id, a.currency_code, (o.paid_at at time zone v_tz)::date;

  -- Frais de livraison et de retour prélevés par le transporteur sur le portefeuille
  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, reference)
  select v_org, a.id, 'fee', -sum(fx.cost), a.currency_code,
         (fx.d::timestamp + interval '21 hours') at time zone v_tz,
         'Frais transporteur ' || to_char(fx.d, 'YYYY-MM-DD')
  from (
    select o.carrier_id, o.market_id, (coalesce(s.delivered_at, o.returned_at) at time zone v_tz)::date as d,
           s.cost + coalesce(r.return_cost, 0) as cost
    from shipments s
    join orders o on o.id = s.order_id
    left join returns r on r.order_id = o.id
    where s.organization_id = v_org and s.cost is not null
      and coalesce(s.delivered_at, o.returned_at) <= now()
  ) fx
  join cash_accounts a on a.carrier_id = fx.carrier_id and a.market_id = fx.market_id and a.type = 'carrier_wallet'
  group by a.id, a.currency_code, fx.d;

  -- Encaissements carte (agrégés par jour et devise) + commissions du prestataire + remboursements
  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, reference)
  select v_org, a.id, t.type, t.amount, a.currency_code,
         (t.d::timestamp + interval '22 hours') at time zone v_tz, t.ref
  from (
    select o.currency_code, (o.paid_at at time zone v_tz)::date as d, 'collection' as type,
           sum(o.total_amount) as amount, 'Carte ' || to_char((o.paid_at at time zone v_tz)::date, 'YYYY-MM-DD') as ref
    from orders o
    where o.organization_id = v_org and o.payment_method = 'card' and o.paid_at is not null
    group by 1, 2
    union all
    select o.currency_code, (o.paid_at at time zone v_tz)::date, 'fee',
           -round(sum(o.total_amount) * (c ->> 'card_fee_pct')::numeric / 100, 2), 'Commission prestataire'
    from orders o
    where o.organization_id = v_org and o.payment_method = 'card' and o.paid_at is not null
      and (c ->> 'card_fee_pct')::numeric > 0
    group by 1, 2
    union all
    select o.currency_code, (coalesce(o.returned_at, o.cancelled_at) at time zone v_tz)::date, 'refund',
           -sum(o.total_amount), 'Remboursements'
    from orders o
    where o.organization_id = v_org and o.payment_method = 'card' and o.payment_status = 'refunded'
      and coalesce(o.returned_at, o.cancelled_at) <= now()
    group by 1, 2
  ) t
  join cash_accounts a on a.organization_id = v_org and a.type = 'payment_provider' and a.currency_code = t.currency_code
  where t.amount <> 0;

  -- Paiements de factures B2B (directement en banque, convertis en devise de base)
  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, order_id, reference)
  select v_org, v_bank, 'collection', round(o.total_amount * o.fx_to_base, 2), v_base, o.paid_at, o.id,
         'Facture ' || o.order_number
  from orders o
  where o.organization_id = v_org and o.payment_method = 'invoice' and o.payment_status = 'paid';

  -- Reversements hebdomadaires portefeuilles / prestataires → banque (avec décalage)
  with weekly as (
    select t.account_id, a.currency_code,
           date_trunc('week', t.occurred_at at time zone v_tz)::date as week_start,
           sum(t.amount) as net
    from cash_transactions t
    join cash_accounts a on a.id = t.account_id
    where t.organization_id = v_org and a.type in ('carrier_wallet', 'payment_provider')
    group by 1, 2, 3
  ), remit as (
    select w.*, gen_random_uuid() as grp,
           ((w.week_start + 7 + (c ->> 'remittance_lag_days')::int)::timestamp + interval '11 hours') at time zone v_tz as at
    from weekly w
    where w.net > 0
  )
  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, transfer_group, reference)
  select v_org, r.account_id, 'remittance_out', -r.net, r.currency_code, r.at, r.grp,
         'Reversement semaine du ' || to_char(r.week_start, 'YYYY-MM-DD')
  from remit r where r.at <= now()
  union all
  select v_org, v_bank, 'remittance_in',
         round(r.net * private.fx_rate(v_org, r.currency_code, r.at::date), 2), v_base, r.at, r.grp,
         'Reversement semaine du ' || to_char(r.week_start, 'YYYY-MM-DD')
  from remit r where r.at <= now();

  -- Charges fixes mensuelles (et sortie de banque correspondante)
  with ins as (
    insert into expenses (organization_id, market_id, category, description, amount, currency_code, incurred_on,
                          is_recurring, cash_account_id)
    select v_org, m.id, e.v ->> 'category', e.v ->> 'description',
           (e.v ->> 'amount')::numeric, v_base, greatest(v_start, mo::date), true, v_bank
    from jsonb_array_elements(c -> 'expenses') e(v)
    cross join generate_series(date_trunc('month', v_start), date_trunc('month', current_date), interval '1 month') mo
    left join s_markets m on m.code = e.v ->> 'market'
    returning amount, incurred_on, description
  )
  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, note)
  select v_org, v_bank, 'expense', -amount, v_base,
         (incurred_on::timestamp + interval '8 hours') at time zone v_tz, description
  from ins;

  -- Sorties hebdomadaires : publicité, transporteurs facturés, commissions partenaires
  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, note)
  select v_org, v_bank, 'expense', -round(x.amount, 2), v_base,
         ((x.week_start + 7)::timestamp + interval '9 hours') at time zone v_tz, x.note
  from (
    select date_trunc('week', ms.spend_date)::date as week_start, sum(ms.spend * ms.fx_to_base) as amount,
           'Dépenses publicitaires' as note
    from marketing_spend ms where ms.organization_id = v_org
    group by 1
    union all
    select date_trunc('week', s.delivered_at at time zone v_tz)::date, sum(s.cost * s.fx_to_base), 'Factures transporteurs'
    from shipments s
    join carriers ca on ca.id = s.carrier_id
    where s.organization_id = v_org and not ca.collects_cash and s.cost is not null and s.delivered_at is not null
    group by 1
    union all
    select date_trunc('week', o.delivered_at at time zone v_tz)::date, sum(o.commission_amount * o.fx_to_base),
           'Commissions partenaires'
    from orders o
    where o.organization_id = v_org and o.status = 'delivered' and o.commission_amount > 0
    group by 1
  ) x
  where x.amount > 0 and (x.week_start + 7) <= current_date;

  -- Paiement des commandes fournisseurs
  insert into cash_transactions (organization_id, account_id, type, amount, currency_code, occurred_at, note)
  select v_org, v_bank, 'expense',
         -round(sum(ii.quantity_sent * ii.unit_cost) + max(ib.freight_cost), 2), v_base,
         greatest(ib.ordered_at, (v_start::timestamp at time zone v_tz)), 'Achat fournisseur ' || ib.reference
  from inbound_shipments ib
  join inbound_shipment_items ii on ii.inbound_shipment_id = ib.id
  where ib.organization_id = v_org
  group by ib.id;

  -- ---------------------------------------------------------------------------
  -- Objectifs, règles d'alerte, intégrations
  -- ---------------------------------------------------------------------------
  insert into kpi_targets (organization_id, metric, period, target_value, valid_from)
  values
    (v_org, 'orders_delivered',    'day',   (c -> 'targets' ->> 'orders_delivered')::numeric,          v_start),
    (v_org, 'delivery_rate',       'week',  (c -> 'targets' ->> 'delivery_rate')::numeric,             v_start),
    (v_org, 'confirmation_rate',   'week',  (c -> 'targets' ->> 'confirmation_rate')::numeric,         v_start),
    (v_org, 'contribution_margin', 'month', (c -> 'targets' ->> 'contribution_margin_month')::numeric, v_start);

  insert into alert_rules (organization_id, name, metric, operator, threshold, window_days, severity)
  values
    (v_org, 'Taux de livraison en baisse',   'delivery_rate',       'lt',  (c -> 'targets' ->> 'delivery_rate')::numeric - 8,     7, 'critical'),
    (v_org, 'Taux de confirmation faible',   'confirmation_rate',   'lt',  (c -> 'targets' ->> 'confirmation_rate')::numeric - 8, 7, 'warning'),
    (v_org, 'Taux de retour élevé',          'return_rate',         'gt',  case when p_profile = 'ecommerce_cod' then 30 else 6 end, 7, 'warning'),
    (v_org, 'Marge de contribution négative', 'contribution_margin', 'lt', 0,  7, 'critical'),
    (v_org, 'Couverture de stock faible',    'stock_coverage_days', 'lt',  10, 30, 'warning'),
    (v_org, 'ROAS publicitaire insuffisant', 'roas',                'lt',  2,  14, 'warning');

  if c -> 'alerts' ? 'cash_in_transit_max' then
    insert into alert_rules (organization_id, name, metric, operator, threshold, window_days, severity)
    values (v_org, 'Cash non reversé trop élevé', 'cash_in_transit', 'gt',
            (c -> 'alerts' ->> 'cash_in_transit_max')::numeric, 1, 'warning');
  end if;
  if c -> 'alerts' ? 'receivables_overdue_max' then
    insert into alert_rules (organization_id, name, metric, operator, threshold, window_days, severity)
    values (v_org, 'Créances en retard élevées', 'receivables_overdue', 'gt',
            (c -> 'alerts' ->> 'receivables_overdue_max')::numeric, 1, 'warning');
  end if;

  with ins as (
    insert into integrations (organization_id, provider, name, status, last_synced_at)
    select v_org, e.v ->> 'provider', e.v ->> 'name', 'active', now() - interval '1 minute' * floor(random() * 50)
    from jsonb_array_elements(c -> 'integrations') e(v)
    returning id, name
  )
  insert into status_mappings (organization_id, integration_id, source_status, order_status, payment_status,
                               counts_as_contact_attempt)
  select v_org, ins.id, mp ->> 0, (mp ->> 1)::order_status, (mp ->> 2)::payment_status, (mp ->> 3)::boolean
  from ins
  join jsonb_array_elements(c -> 'integrations') e(v) on e.v ->> 'name' = ins.name
  cross join lateral jsonb_array_elements(coalesce(e.v -> 'mappings', '[]'::jsonb)) mp;

  drop table if exists s_markets, s_channels, s_products, s_carriers, s_cm, s_wh, s_campaigns,
    s_customers, s_cust_count, s_orders, s_final, s_lines, s_items, s_sales_daily, s_ret_daily, s_inb, s_inb_hdr;

  return v_org;
end;
$$;

-- Crée les trois entreprises de démonstration.
create or replace function private.seed_demo_all(p_days integer default 365)
returns table (organization text, organization_id uuid)
language plpgsql
set search_path = public, private
as $$
declare
  p text;
begin
  foreach p in array array['ecommerce_cod', 'retail', 'b2b'] loop
    organization := p;
    organization_id := private.seed_demo_organization(p, p_days, 0.42);
    return next;
  end loop;
end;
$$;

-- Donne à un utilisateur existant l'accès à toutes les organisations de démo.
create or replace function private.grant_demo_access(p_email text, p_role public.org_role default 'member')
returns integer
language plpgsql
set search_path = public, private
as $$
declare
  v_uid uuid;
  v_n   integer;
begin
  select id into v_uid from auth.users where lower(email) = lower(p_email);
  if v_uid is null then
    raise exception 'No auth user with email %', p_email;
  end if;

  insert into memberships (organization_id, user_id, role)
  select o.id, v_uid, p_role from organizations o where o.is_demo
  on conflict (organization_id, user_id) do update set role = excluded.role;

  get diagnostics v_n = row_count;
  return v_n;
end;
$$;

revoke all on function private.seed_demo_organization(text, integer, double precision) from public, anon, authenticated;
revoke all on function private.seed_demo_all(integer) from public, anon, authenticated;
revoke all on function private.grant_demo_access(text, public.org_role) from public, anon, authenticated;
