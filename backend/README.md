# Backend — `@ceo/backend`

Logique métier, accès aux données, Server Actions, routes HTTP et base de données du CEO Dashboard.

Le backend **décide et stocke** : il calcule les indicateurs, applique les droits, importe les commandes et prépare les données du Copilot IA. Il ne connaît rien de l'interface (ni textes traduits, ni composants). Le paquet est écrit en **TypeScript** et compilé par Next.js avec le [frontend](../frontend/README.md) : on obtient une seule application déployée, mais deux responsabilités clairement séparées.

**Stack :** TypeScript · Supabase (PostgreSQL, Auth, RLS, RPC) · `@supabase/ssr` · SDK `openai` (pour toute API compatible) · Vitest

## Sommaire

- [Principes](#principes)
- [Les quatre couches](#les-quatre-couches)
- [Base de données](#base-de-données)
- [Contexte de requête et droits](#contexte-de-requête-et-droits)
- [Lecture des données](#lecture-des-données)
- [Moteur de KPI](#moteur-de-kpi)
- [Intégrations : import CSV et webhooks](#intégrations--import-csv-et-webhooks)
- [Copilot IA](#copilot-ia)
- [Authentification](#authentification)
- [Server Actions](#server-actions)
- [Sécurité](#sécurité)
- [Tests](#tests)
- [Ajouter…](#ajouter)
- [Scripts](#scripts)
- [Arborescence](#arborescence)

## Principes

Quatre décisions structurent tout le backend :

1. **La base applique les droits, pas le code.** Chaque table porte un `organization_id`, protégé par des politiques RLS. Une requête oubliée ou mal écrite côté TypeScript ne peut pas lire les données d'une autre entreprise.
2. **SQL pour agréger, TypeScript pour décider.** PostgreSQL renvoie des agrégats compacts par jour × marché × canal. Les taux, comparaisons, objectifs, priorités et alertes sont calculés en TypeScript, par des fonctions pures et testées.
3. **Le LLM ne calcule rien.** Le Copilot reçoit un résumé déjà calculé par le moteur de KPI et se contente de l'expliquer.
4. **Ce qui est pur est isolé.** Toute la logique testable (KPI, normalisation des imports, prompt) vit dans `core/`, sans base ni réseau : elle se teste en millisecondes et s'exécute même dans le navigateur.

## Les quatre couches

Chaque couche ne dépend que de celles du dessous.

```mermaid
flowchart TB
  FE["frontend/<br/>pages, formulaires, route.ts"]
  subgraph BE["@ceo/backend"]
    HTTP["http/<br/>Copilot · webhook · confirmation e-mail"]
    ACT["actions/<br/>Server Actions"]
    SRV["server/<br/>contexte · données · ingestion · LLM"]
    CORE["core/<br/>KPI · imports · prompt · dates<br/>(fonctions pures)"]
  end
  DB[(PostgreSQL<br/>RLS + RPC)]
  LLM[(LLM compatible OpenAI)]

  FE --> HTTP
  FE --> ACT
  FE --> SRV
  FE -. composants client .-> CORE
  HTTP --> SRV
  ACT --> SRV
  SRV --> CORE
  SRV --> DB
  HTTP --> LLM
```

| Point d'entrée | Dossier | Rôle | Utilisable depuis |
| --- | --- | --- | --- |
| `@ceo/backend/http/*` | `src/http/` | Gestionnaires des routes HTTP | fichiers `route.ts` du frontend |
| `@ceo/backend/actions/*` | `src/actions/` | Server Actions (`"use server"`) | formulaires, y compris les composants client |
| `@ceo/backend/server/*` | `src/server/` | Contexte, lectures, ingestion, LLM. Marqué `server-only` | composants serveur du frontend |
| `@ceo/backend/core/*` | `src/core/` | Fonctions pures, sans I/O | partout, navigateur compris |

Les points d'entrée sont déclarés dans le champ `exports` de [`package.json`](package.json) : le frontend ne peut pas importer un fichier interne qui n'y figure pas. `server/session.ts` est la seule exception à `server-only`, parce que le proxy Next.js l'appelle hors de la couche React Server.

## Base de données

Le schéma est défini par **11 migrations** SQL dans [`supabase/migrations/`](supabase/migrations/), assemblées en un seul fichier [`install.sql`](supabase/install.sql) par `npm run db:build`. La CI vérifie que ce fichier est à jour.

| Migration | Contenu |
| --- | --- |
| `0001_tenancy` | Entreprises, profils, appartenances, invitations ; fonctions de droits (`is_member`, `can_write`, `is_admin`, `can_read_financials`…) et `create_organization` |
| `0002_reference_data` | Référentiels configurables : devises, marchés, taux de change historisés (avec le trigger qui fige `fx_to_base`), entrepôts, transporteurs, canaux, produits et coûts, clients |
| `0003_sales` | Campagnes, commandes (jalons horodatés par trigger), historique des statuts, articles (coût figé à la commande), expéditions, retours, dépenses marketing |
| `0004_inventory_finance` | Paramètres de stock, arrivages, mouvements de stock, comptes de trésorerie, transactions, charges |
| `0005_kpi_alerts` | Objectifs (`kpi_targets`), règles d'alerte, conversations du Copilot |
| `0006_integrations` | Sources de données, enregistrements bruts, correspondances de statuts, historique des synchronisations |
| `0007_analytics_views` | Vues `security_invoker` : économie de chaque commande, métriques quotidiennes, niveaux de stock, soldes de trésorerie, créances |
| `0008_rls` | Politiques Row Level Security sur toutes les tables |
| `0009_api_functions` | Fonctions d'agrégation (RPC) appelées par le backend |
| `0010_api_grants` | Droits d'exécution de l'API |
| `0011_market_filters_and_service_role` | Filtre marché dans les RPC, droits du rôle `service_role` |

**Multi-entreprises.** Les politiques RLS (`0008`) s'appuient sur les fonctions `SECURITY DEFINER` de `0001` (`private.is_member`, `private.can_read_financials`…), qui lisent la table des appartenances. Les vues sont en `security_invoker` et les RPC en `SECURITY INVOKER` : elles s'exécutent avec les droits de l'utilisateur, et non avec ceux du propriétaire de la base.

**Modèle générique.** Une seule table `orders` avec un cycle de vie normalisé (`pending → confirmed → shipped → delivered`, plus `cancelled` et `returned`), le paiement étant suivi à part. Chaque montant garde sa devise, avec un taux vers la devise de référence (`fx_to_base`) figé par trigger au moment de l'opération.

**Données de démo.** [`seed/`](supabase/seed/) génère 3 entreprises fictives avec 12 mois d'historique : un e-commerce en paiement à la livraison sur 4 pays d'Afrique, une enseigne déco (4 magasins + boutique en ligne) et un distributeur B2B avec factures à 30 jours. Le détail du modèle et l'installation sont dans [`supabase/README.md`](supabase/README.md).

## Contexte de requête et droits

[`server/context.ts`](src/server/context.ts) expose `getAppContext()`, appelé au début de chaque page, action ou route protégée :

1. vérifie la session Supabase (sinon redirection vers `/login`) ;
2. charge les entreprises de l'utilisateur (sinon redirection vers `/onboarding`) ;
3. choisit l'**entreprise active** d'après un cookie, **uniquement si l'utilisateur en est membre** ;
4. en déduit le rôle et les droits ;
5. résout la langue et la date du jour **dans le fuseau horaire de l'entreprise**.

Le résultat est mis en cache par requête (`cache()` de React) : le layout, la page et les fonctions de données partagent un seul appel.

| Rôle | `canSeeFinancials` (coûts, marges, trésorerie, intégrations) | `canWrite` | `isAdmin` (paramètres, sources de données) |
| --- | --- | --- | --- |
| owner | ✓ | ✓ | ✓ |
| admin | ✓ | ✓ | ✓ |
| manager | — | ✓ | — |
| analyst | ✓ | — | — |
| member | — | — | — |

## Lecture des données

[`server/data.ts`](src/server/data.ts) regroupe les lectures du dashboard. Toutes prennent le contexte en premier argument et filtrent sur `ctx.org.id`, en plus de la RLS.

| Fonction | Source | Rôle |
| --- | --- | --- |
| `readFilters` | paramètres d'URL | Valide la période et le marché (un marché inconnu est ignoré) |
| `loadDimensions` | tables | Marchés, canaux, transporteurs, produits, entrepôts |
| `loadMetrics` / `loadPeriodMetrics` | RPC `get_daily_metrics` | Agrégats quotidiens par marché × canal (période en cours + précédente) |
| `loadTargets`, `loadAlertRules` | tables | Objectifs et règles d'alerte |
| `loadRecentOrders` | table | Dernières commandes, paginées |
| `loadCarrierMetrics`, `loadProductMetrics` | RPC | Performance par transporteur et par produit |
| `loadInventory` | table | Niveaux de stock, couverture, arrivages |
| `loadCashBalances`, `loadReceivablesAging`, `loadCashHistory`, `loadExpenses` | tables et RPC | Trésorerie, créances par ancienneté, charges |
| `loadAlertSnapshot`, `loadAlertRows` | plusieurs | Valeurs nécessaires à l'évaluation des alertes |

Les autres modules de `server/` suivent le même modèle : `organization.ts` (membres), `integrations.ts` (sources, synchronisations, correspondances), `copilot.ts` (dernière conversation), `auth.ts` (état de connexion, onboarding), `features.ts` (options activées par la configuration).

**Deux optimisations notables :**

- **Format compact.** `get_daily_metrics` renvoie un tableau de tableaux en `jsonb`, et non une ligne d'objet par jour × marché × canal. Un an de données tient ainsi dans une seule réponse, sans atteindre la limite de lignes de l'API. `decodeMetricRows()` le reconvertit en objets typés.
- **Masquage des coûts.** Pour un rôle sans accès financier, `maskFinancials()` met à zéro coût des produits, logistique, retours et commissions **avant** que les données n'atteignent l'interface ou le Copilot. La RLS protège déjà la base : c'est une seconde barrière, au niveau de l'application.

## Moteur de KPI

[`core/kpi/`](src/core/kpi/) est fait de **fonctions pures** : mêmes entrées, mêmes sorties, aucun accès à la base.

**`metrics.ts`** : à partir des totaux (commandes par statut, CA, coûts, dépense publicitaire, leads…), `computeKpis()` calcule taux de confirmation, de livraison, de retour et d'annulation, panier moyen, marge de contribution, ROAS, coût par livraison, coût par lead. On y trouve aussi :

- `relativeChange()` pour les montants (+12 %) et `pointChange()` pour les taux (+3 pts), deux comparaisons différentes à ne pas confondre ;
- `dailySeries()`, `rollingRatio()` (moyenne glissante sur 7 jours), `bucketSeries()` (regroupement par semaine ou par mois selon la longueur de la période) ;
- `groupTotals()` pour les ventilations par marché ou par canal.

> **Choix de mesure.** Le taux de livraison est calculé sur les **événements** de la période : livraisons / (livraisons + retours). Une mesure par cohorte de commandes surestimerait les périodes récentes, dont les retours ne sont pas encore arrivés.

**`targets.ts`** : `resolveTargets()` choisit l'objectif applicable à une date. Il prend le plus récent encore valide, en préférant un objectif propre au marché filtré.

**`bottlenecks.ts`** : `analyzeBottlenecks()` produit la liste **« Priorités »** de la vue d'ensemble. Chaque problème est chiffré en **livraisons gagnées par jour** s'il était corrigé, ce qui permet de les comparer entre eux :

| Goulot | Impact estimé |
| --- | --- |
| Confirmation sous l'objectif | commandes/jour × écart de taux × part expédiée × taux de livraison |
| Livraison sous l'objectif | colis finalisés/jour × écart de taux |
| Volume insuffisant | écart restant **après** correction des deux taux, converti en commandes à générer |
| Marché non rentable | classé après le funnel, par ampleur de la perte |

**`alerts.ts`** : `evaluateRules()` évalue les règles configurées par l'entreprise.
- Opérateurs : `<`, `≤`, `>`, `≥`, baisse ou hausse en % par rapport à la fenêtre précédente.
- Fenêtres glissantes, en excluant le jour en cours (incomplet), éventuellement limitées à un marché.
- Dix métriques : taux, marge, ROAS, coût par livraison, livraisons par jour, ainsi que la couverture de stock, le cash chez les transporteurs et les créances en retard, lues sur un instantané.

**`dates.ts`** : périodes (`7d`, `30d`, `90d`, `12m`, mois et année en cours) et leur période de comparaison, calculs sur des dates ISO, « aujourd'hui » dans un fuseau donné.

## Intégrations : import CSV et webhooks

Les commandes arrivent de deux façons, et passent par **le même pipeline** :

```mermaid
sequenceDiagram
  participant S as Source
  participant N as core/integrations/normalize
  participant I as server/ingest
  participant DB as PostgreSQL

  S->>N: lignes brutes (CSV ou JSON)
  N->>N: colonnes FR/EN, montants, dates, statuts
  N->>I: commandes normalisées (ou erreur par ligne)
  I->>DB: 1. raw_records (trace brute, idempotente)
  I->>DB: 2-3. marchés, canaux, produits : retrouvés ou créés
  I->>DB: 4. clients (clé : téléphone, sinon nom)
  I->>DB: 5-6. commandes existantes mises à jour (par external_id)
  I->>DB: 7. nouvelles commandes + articles
  I->>DB: sync_runs (bilan de la synchronisation)
```

**Normalisation** ([`core/integrations/normalize.ts`](src/core/integrations/normalize.ts)), pour accepter des fichiers réels sans préparation :

- **Colonnes** : `guessMapping()` reconnaît les en-têtes usuels en français et en anglais (« N° commande », « Order ID », « Montant total »…), accents et casse ignorés.
- **Montants** : formats `12 500`, `12.500,00`, `12,500.00`, avec ou sans symbole monétaire.
- **Dates** : jour ou mois en premier, avec ou sans heure, ISO.
- **Statuts** : traduits par la table de correspondance de la source, sinon détectés automatiquement en français et en anglais (« Livrée », « En cours de livraison », « Delivered »…).

**Lecture CSV** ([`core/integrations/csv.ts`](src/core/integrations/csv.ts)) : détection du séparateur (`,` `;` tabulation `|`), guillemets, retours à la ligne dans les champs, BOM UTF-8.

**Ingestion** ([`server/ingest.ts`](src/server/ingest.ts)) :

- Idempotente : réimporter le même fichier **met à jour** les commandes au lieu de les dupliquer.
- Les doublons à l'intérieur d'un même lot sont fusionnés.
- Les dates manquantes (expédition, livraison) prennent la date connue la plus proche, pour garder un historique cohérent.
- Le taux de change est recalculé par trigger quand la devise ou la date change.

**Deux points d'entrée :**

| | Import CSV | Webhook |
| --- | --- | --- |
| Déclenché par | Server Action `importOrdersBatch` | `POST /api/integrations/<id>/webhook` |
| Authentification | session de l'utilisateur, rôle administrateur | en-tête `x-webhook-secret` propre à chaque source |
| Client Supabase | celui de l'utilisateur (RLS appliquée) | `service_role`, **seulement après** vérification du secret |
| Taille | lots de 300 lignes, re-normalisées côté serveur | 500 commandes au plus par appel |

## Copilot IA

```mermaid
flowchart LR
  Q[Question] --> C[getAppContext<br/>rôle, entreprise]
  C --> S[buildCopilotSnapshot<br/>30 derniers jours]
  S --> P[buildSystemPrompt<br/>règles + chiffres]
  P --> L[LLM]
  L -- streaming --> R[Réponse]
  R --> DB[(conversation<br/>enregistrée)]
```

1. **Snapshot déterministe** ([`server/copilot-snapshot.ts`](src/server/copilot-snapshot.ts)) : KPI des 30 derniers jours comparés à la période précédente, priorités déjà classées, alertes déclenchées, produits en risque de rupture, trésorerie. **Les données financières sont retirées** si le rôle n'y a pas accès.
2. **Prompt système** ([`core/copilot/prompt.ts`](src/core/copilot/prompt.ts), FR et EN) : interdiction d'inventer ou de recalculer un chiffre, ordre des priorités imposé, rappel explicite quand les données financières sont masquées. Il est couvert par des tests.
3. **Route** ([`http/copilot.ts`](src/http/copilot.ts)) : valide le message (2 000 caractères au plus), reprend l'historique (10 messages) et diffuse la réponse **en streaming**. L'identifiant de conversation est renvoyé dans l'en-tête `x-conversation-id`.
4. **Fournisseur interchangeable** ([`server/llm.ts`](src/server/llm.ts)) : n'importe quelle API compatible OpenAI (Groq par défaut, palier gratuit ; Gemini, OpenRouter, Ollama…), réglée par trois variables d'environnement. Pour les modèles à raisonnement, l'effort est réglé sur « faible » par défaut : il s'agit de reformuler une analyse déjà faite, pas de la refaire.
5. **Compte démo partagé** : aucune conversation n'est enregistrée, sinon chaque visiteur verrait celles des autres.

## Authentification

- **Session** ([`server/session.ts`](src/server/session.ts)) : `updateSession()` rafraîchit les cookies Supabase à chaque requête. Le proxy du frontend l'appelle avant de décider d'une redirection.
- **Confirmation d'e-mail** ([`http/auth-confirm.ts`](src/http/auth-confirm.ts)) :
  - accepte deux formats de lien : `token_hash` (vérifié côté serveur, fonctionne quel que soit l'appareil) et `code` (flux PKCE par défaut de Supabase) ;
  - renvoie un message précis en cas d'échec : adresse déjà confirmée, lien expiré ou invalide ;
  - le paramètre `next` n'accepte que des chemins internes, pour empêcher une **redirection ouverte** vers un site externe.
- **Compte démo** : `signInDemo` connecte au compte partagé défini dans la configuration, et `joinDemo` donne à un utilisateur l'accès Analyste aux entreprises de démo. Le client `service_role` n'est utilisé que pour cette opération précise.

## Server Actions

| Action | Droits vérifiés | Effet |
| --- | --- | --- |
| `switchOrganization` | membre de l'entreprise visée | Change l'entreprise active (cookie) |
| `setLocale` | — | Change la langue (cookie) |
| `signOut` | — | Déconnexion |
| `signInDemo` | compte démo configuré | Connexion au compte partagé |
| `createOrganization` | utilisateur connecté | Crée l'entreprise via la RPC `create_organization` (le créateur devient propriétaire) |
| `joinDemo` | utilisateur connecté | Accès Analyste aux entreprises de démo |
| `updateOrganization` | `isAdmin` | Nom, fuseau, langue par défaut, couleur de marque (validée) |
| `importOrdersBatch` | `isAdmin` | Import d'un lot CSV, re-normalisé côté serveur |
| `createIntegration` | `isAdmin` | Nouvelle source de données |
| `addStatusMapping` / `deleteStatusMapping` | `isAdmin` | Correspondance de statuts |

Chaque action vérifie elle-même les droits **côté serveur** : masquer un bouton dans l'interface ne suffit pas. Après une écriture, `revalidatePath()` rafraîchit les pages concernées.

## Sécurité

| Risque | Protection |
| --- | --- |
| Lire les données d'une autre entreprise | RLS sur toutes les tables + filtre `organization_id` dans chaque requête |
| Sélectionner une entreprise dont on n'est pas membre | Le cookie d'entreprise active n'est accepté que s'il correspond à une appartenance |
| Accès aux coûts et marges par un rôle non autorisé | RLS (`can_read_financials`) + `maskFinancials()` + snapshot du Copilot filtré |
| Fuite de la clé `service_role` | Jamais préfixée `NEXT_PUBLIC_`, modules `server-only`, utilisée seulement pour le webhook (après vérification du secret) et l'accès démo |
| Deviner un secret de webhook | Comparaison à temps constant (`timingSafeEqual`), même réponse que la source existe ou non |
| Données d'import falsifiées depuis le navigateur | Chaque lot est re-normalisé côté serveur, taille limitée |
| Redirection ouverte après confirmation d'e-mail | `next` limité aux chemins internes |
| Le LLM invente des chiffres | Il ne reçoit que des chiffres calculés, avec un prompt qui lui interdit d'en produire |

## Tests

```bash
npm test            # depuis la racine : 50 tests Vitest, quelques secondes
```

| Suite | Ce qui est vérifié |
| --- | --- |
| [`core/kpi/kpi.test.ts`](src/core/kpi/kpi.test.ts) | Périodes et dates, métriques dérivées, variations, séries et moyennes glissantes, résolution des objectifs, classement des goulots, évaluation des alertes |
| [`core/integrations/integrations.test.ts`](src/core/integrations/integrations.test.ts) | CSV (guillemets, BOM, multilignes, séparateurs), détection des colonnes, montants FR/EN, dates, statuts |
| [`core/copilot/prompt.test.ts`](src/core/copilot/prompt.test.ts) | Règles du prompt dans les deux langues, masquage des données financières |

Le SQL (migrations, données de démo, RLS) a été validé sur PostgreSQL (PGlite) : cohérence entre RPC et vues, isolation entre entreprises, comportement de chaque rôle.

## Ajouter…

**Une lecture de données.** Créer ou compléter un module de `src/server/` :

```ts
import "server-only";
import type { AppContext } from "./context";

export async function loadQuelqueChose(ctx: AppContext) {
  const { data } = await ctx.supabase
    .from("…")
    .select("…")
    .eq("organization_id", ctx.org.id);
  return data ?? [];
}
```

**Une écriture.** Ajouter une Server Action dans `src/actions/` : appeler `getAppContext()`, vérifier les droits (`ctx.isAdmin`, `ctx.canWrite`…), écrire, puis `revalidatePath(…)`.

**Un calcul.** Écrire une fonction pure dans `src/core/` avec son fichier `*.test.ts`, puis l'appeler depuis `src/server/`.

**Une route HTTP.** Écrire le gestionnaire dans `src/http/`, puis l'exposer côté frontend par un fichier d'une ligne, par exemple `frontend/app/api/<nom>/route.ts` :

```ts
export { POST } from "@ceo/backend/http/<nom>";
```

**Une évolution du schéma.** Ajouter une migration numérotée dans `supabase/migrations/`, puis lancer `npm run db:build` pour régénérer `install.sql`.

## Scripts

Depuis la racine du dépôt :

| Commande | Rôle |
| --- | --- |
| `npm test` | Tests Vitest de `src/core/` |
| `npm run typecheck` | Vérification TypeScript (frontend et backend) |
| `npm run db:build` | Régénère `supabase/install.sql` à partir des migrations |
| `npm run demo:user` | Crée ou réinitialise le compte démo partagé, avec accès Analyste aux entreprises de démo |

## Arborescence

```text
backend/
├─ src/
│  ├─ core/                       Fonctions pures, testées
│  │  ├─ kpi/                     metrics, targets, bottlenecks, alerts (+ tests)
│  │  ├─ integrations/            csv, normalize (+ tests)
│  │  ├─ copilot/                 prompt (+ tests)
│  │  ├─ dates.ts                 Périodes et dates
│  │  └─ locale.ts                Langues prises en charge
│  ├─ server/                     server-only
│  │  ├─ context.ts               getAppContext() : utilisateur, entreprise, rôle, droits
│  │  ├─ data.ts                  Lectures du dashboard
│  │  ├─ organization.ts  integrations.ts  copilot.ts  auth.ts  features.ts
│  │  ├─ ingest.ts                Écriture des commandes importées
│  │  ├─ copilot-snapshot.ts  llm.ts
│  │  ├─ supabase.ts              Clients Supabase (utilisateur et service_role)
│  │  └─ session.ts               Rafraîchissement de session pour le proxy
│  ├─ actions/                    account.ts, integrations.ts
│  └─ http/                       copilot.ts, integration-webhook.ts, auth-confirm.ts
├─ supabase/
│  ├─ migrations/                 0001 → 0011
│  ├─ seed/                       Générateur et profils de démo
│  ├─ install.sql                 Généré par npm run db:build
│  └─ README.md                   Modèle de données détaillé
├─ scripts/                       build-install-sql.mjs, create-demo-user.mjs
├─ package.json                   Points d'entrée publics (exports)
├─ tsconfig.json
└─ vitest.config.ts
```
