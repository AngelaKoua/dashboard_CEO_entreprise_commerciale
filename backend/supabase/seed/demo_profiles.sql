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
