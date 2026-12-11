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
