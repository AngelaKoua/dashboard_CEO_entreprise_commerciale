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
