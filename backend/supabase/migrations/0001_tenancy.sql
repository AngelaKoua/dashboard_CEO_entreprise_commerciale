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
