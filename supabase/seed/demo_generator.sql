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
