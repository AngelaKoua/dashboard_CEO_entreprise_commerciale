# Base de données — CEO Dashboard

Schéma PostgreSQL (Supabase) **multi-entreprises** et **générique** : il fonctionne aussi bien pour un e-commerce à paiement à la livraison qu'une enseigne de magasins ou un distributeur B2B. Aucune liste de pays, de devises, de prestataires ou de règle métier n'est figée dans le schéma.

## Installation

1. Créer un projet sur [supabase.com](https://supabase.com) (palier gratuit).
2. Dans **SQL Editor**, coller et exécuter **`install.sql`**. Ce fichier est généré par `npm run db:build` (depuis la racine du dépôt) : il réinitialise le schéma, applique toutes les migrations et installe le générateur de démo.
   > ⚠️ `install.sql` commence par supprimer les tables existantes du dashboard. Les comptes `auth.users` ne sont pas touchés.
3. Générer les données de démo, **une requête à la fois** (chacune prend de quelques secondes à une minute) :
   ```sql
   select private.seed_demo_organization('ecommerce_cod');
   select private.seed_demo_organization('retail');
   select private.seed_demo_organization('b2b');
   ```
4. Créer un compte dans l'application (`/login`), puis se donner accès aux entreprises de démo :
   ```sql
   select private.grant_demo_access('ton-email@exemple.com', 'owner');
   ```
   Autre solution : le bouton « Accéder à la démo » de l'écran d'accueil donne un accès **analyst** (lecture seule complète). Il nécessite `SUPABASE_SERVICE_ROLE_KEY`.

Pour appliquer les migrations une par une (ou avec `supabase db reset` via la CLI), elles sont dans `migrations/`, de `0001` à `0011`. Sur une base déjà installée, une nouvelle migration s'exécute seule : par exemple `0011_market_filters_and_service_role.sql`.

## Modèle

```mermaid
erDiagram
  organizations ||--o{ memberships : "a"
  organizations ||--o{ markets : "opère sur"
  organizations ||--o{ products : "vend"
  organizations ||--o{ channels : "acquiert via"
  organizations ||--o{ carriers : "expédie avec"
  markets ||--o{ orders : ""
  channels ||--o{ orders : ""
  customers ||--o{ orders : "passe"
  orders ||--|{ order_items : "contient"
  orders ||--o{ order_events : "historique"
  orders ||--o{ shipments : "expédiée par"
  orders ||--o{ returns : ""
  products ||--o{ order_items : ""
  products ||--o{ product_costs : "coût historisé"
  products ||--o{ stock_movements : ""
  warehouses ||--o{ stock_movements : ""
  inbound_shipments ||--|{ inbound_shipment_items : ""
  channels ||--o{ marketing_spend : ""
  cash_accounts ||--o{ cash_transactions : "grand livre"
  integrations ||--o{ raw_records : "données brutes"
  integrations ||--o{ status_mappings : "traduit les statuts"
  alert_rules ||--o{ alerts : "déclenche"
```

| Domaine | Tables | Rôle |
|---|---|---|
| Comptes | `organizations`, `memberships`, `invitations`, `profiles` | Multi-entreprises ; rôles `owner` / `admin` / `manager` / `analyst` / `member` |
| Référentiels | `currencies`, `fx_rates`, `markets`, `warehouses`, `carriers`, `carrier_markets`, `channels`, `products`, `product_costs`, `customers`, `suppliers` | Tout est configurable par entreprise |
| Ventes | `campaigns`, `orders`, `order_items`, `order_events`, `shipments`, `returns`, `marketing_spend` | Une seule table de commandes pour toutes les sources |
| Stock | `inventory_settings`, `inbound_shipments`, `inbound_shipment_items`, `stock_movements` | Journal des mouvements = source de vérité |
| Finance | `cash_accounts`, `cash_transactions`, `expenses` | Le cash en transit est le solde des comptes `carrier_wallet` |
| Pilotage | `kpi_targets`, `alert_rules`, `alerts`, `copilot_conversations`, `copilot_messages` | Métriques identifiées par une clé texte |
| Intégrations | `integrations`, `sync_runs`, `raw_records`, `status_mappings` | Pipeline : connecteur → JSON brut → normalisation |

### Choix de conception

- **Statuts normalisés.** Une commande suit `pending → confirmed → shipped → delivered`, ou bien `cancelled` / `returned`. Le paiement est suivi à part (`payment_status`) pour couvrir le paiement à la livraison, la carte et la facture à 30 jours. Les statuts propres à chaque source sont traduits via `status_mappings`.
- **Multi-devises.** Chaque montant garde sa devise d'origine plus un `fx_to_base`, figé par trigger au moment de l'opération. Les vues renvoient tout en devise de base (`*_base`).
- **Jalons automatiques.** Changer `status` horodate le jalon correspondant (`confirmed_at`, `delivered_at`…) et écrit une ligne dans `order_events`.
- **Coûts historisés.** Le coût unitaire est figé sur chaque ligne de commande (`unit_cost_base`) à partir de `product_costs`, avec priorité au coût propre au marché.
- **Coût logistique configurable.** On prend le coût réel du transporteur s'il est connu, sinon `markets.default_delivery_cost`. Cela remplace la constante « 11 USD » codée en dur dans la version d'origine.

### Vues analytiques (`0007`)

| Vue | Contenu |
|---|---|
| `v_order_economics` | Économie de chaque commande : CA, COGS, logistique, retours, commissions |
| `v_daily_metrics` | **Vue principale.** Funnel + finance + marketing par jour × marché × canal, marge de contribution |
| `v_product_daily` | Performance par produit |
| `v_inventory_levels` | Stock disponible, entrant, couverture en jours, besoin de réappro |
| `v_cash_balances` | Solde de chaque compte de trésorerie |
| `v_receivables` | Commandes livrées pas encore encaissées, avec ancienneté |

Conventions de date (fuseau horaire de l'entreprise) :
- les compteurs du funnel sont rattachés au **jour de commande** (cohorte) ;
- le chiffre d'affaires est rattaché au **jour de livraison** ;
- la dépense marketing est rattachée à son **jour de dépense**.

### Sécurité (`0008`, `0010`)

La RLS est activée sur toutes les tables et toutes les vues sont en `security_invoker`. Les GRANT explicites de `0010` ouvrent l'accès à l'API ; la RLS filtre ensuite ligne par ligne. Le rôle `anon` n'a accès à rien.

| Rôle | Données opérationnelles | Finance (coûts, trésorerie, charges, intégrations) | Écriture |
|---|---|---|---|
| `owner` / `admin` | lecture | lecture | tout |
| `manager` | lecture | — | données opérationnelles |
| `analyst` | lecture | lecture | — |
| `member` | lecture (marges masquées côté application) | — | — |

Une organisation garde toujours au moins un `owner`. Elle se crée via la RPC `create_organization()`.

### Fonctions d'agrégation (`0009`)

`get_daily_metrics` (format compact jsonb), `get_carrier_metrics` et `get_product_metrics` (filtre marché optionnel, `0011`), `get_expenses_summary`, `get_receivables_aging` et `get_cash_history`. Elles bornent la lecture à la période demandée et renvoient des agrégats. Les indicateurs dérivés (taux, ROAS, objectifs, goulots, alertes) sont calculés dans `backend/src/core/kpi/`, testés unitairement.

## Données de démo

| Profil | Entreprise fictive | Modèle | Volume sur 1 an |
|---|---|---|---|
| `ecommerce_cod` | Maison Baobab | E-commerce, paiement à la livraison, 4 pays (XOF, XAF, MAD), transporteurs qui encaissent | ~29 000 commandes |
| `retail` | Atelier Lumen | 4 magasins (EUR, CHF) + boutique en ligne, carte, TVA incluse | ~23 000 commandes |
| `b2b` | NordTrade Supply | Distributeur industriel (CAD, USD), commerciaux, factures à 30 jours | ~3 300 commandes |

La génération est déterministe pour une graine donnée. Les données racontent volontairement des histoires à analyser :
- un marché peu rentable (Maroc, taux de livraison ~55 %) ;
- un objectif de 50 livraisons par jour pas encore atteint ;
- du cash bloqué chez les transporteurs ;
- des produits en tension de stock ;
- des factures B2B en retard.
