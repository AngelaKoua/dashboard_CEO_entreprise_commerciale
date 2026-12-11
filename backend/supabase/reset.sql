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
