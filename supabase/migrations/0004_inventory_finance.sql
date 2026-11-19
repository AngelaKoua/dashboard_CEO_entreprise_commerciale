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
