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
