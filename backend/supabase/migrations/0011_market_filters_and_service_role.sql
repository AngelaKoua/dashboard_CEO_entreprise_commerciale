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
