# Frontend — `@ceo/frontend`

Interface du CEO Dashboard, construite avec **Next.js 16** (App Router), **React 19**, **Tailwind CSS 4** et **Recharts**.

Le frontend a un seul rôle : **afficher**. Il ne lit ni n'écrit jamais directement dans la base de données et n'appelle pas le LLM. Pour cela, il passe par les fonctions du paquet [`@ceo/backend`](../backend/README.md). Cette règle est vérifiée automatiquement par ESLint.

> Les commandes se lancent depuis la **racine du dépôt** (`npm run dev`, `npm run build`…), qui contient le fichier `.env` partagé. Voir le [README principal](../README.md).

## Sommaire

- [Pages](#pages)
- [Comment une page est rendue](#comment-une-page-est-rendue)
- [Server Components d'abord](#server-components-dabord)
- [Le contexte de page](#le-contexte-de-page)
- [Les filtres vivent dans l'URL](#les-filtres-vivent-dans-lurl)
- [Internationalisation FR / EN](#internationalisation-fr--en)
- [Design system et mode sombre](#design-system-et-mode-sombre)
- [Composants](#composants)
- [Interactions côté navigateur](#interactions-côté-navigateur)
- [Authentification et droits d'accès](#authentification-et-droits-daccès)
- [Chargement et erreurs](#chargement-et-erreurs)
- [Règles de la frontière avec le backend](#règles-de-la-frontière-avec-le-backend)
- [Ajouter une page](#ajouter-une-page)
- [Arborescence](#arborescence)

## Pages

| Route | Contenu | Données (backend) |
| --- | --- | --- |
| `/` | Page de présentation publique, aperçu des modules, accès à la démo | `server/auth`, `server/features` |
| `/login` | Connexion, inscription, renvoi de l'e-mail de confirmation, démo sans compte | `actions/account` + client Supabase du navigateur |
| `/onboarding` | Création de l'entreprise ou accès aux entreprises de démo | `server/auth`, `actions/account` |
| `/dashboard` | Vue d'ensemble : KPI vs période précédente, objectif du jour, funnel, priorités, alertes, performance par marché | `server/data`, `core/kpi/*` |
| `/dashboard/sales` | Taux de confirmation et de livraison (moyenne glissante 7 jours), canaux, dernières commandes paginées | `server/data`, `core/kpi/metrics` |
| `/dashboard/profitability` | Cascade du CA au résultat, marge par marché, canal et produit | `server/data` |
| `/dashboard/marketing` | Dépense, coût par lead, coût par livraison, ROAS par canal | `server/data` |
| `/dashboard/logistics` | Transporteurs (délais, coût par colis, taux de livraison), taux de livraison par marché | `server/data` |
| `/dashboard/inventory` | Couverture en jours, ruptures, réapprovisionnements, arrivages | `server/data` |
| `/dashboard/cash` | Trésorerie disponible, cash chez les transporteurs, créances par ancienneté, charges | `server/data` |
| `/dashboard/alerts` | Règles d'alerte déclenchées / sous contrôle | `server/data`, `core/kpi/alerts` |
| `/dashboard/copilot` | Conversation avec le Copilot IA, réponses en streaming | `server/copilot`, route `/api/copilot` |
| `/dashboard/integrations` | Sources de données, import CSV, webhooks, correspondance des statuts, historique | `server/integrations`, `actions/integrations` |
| `/dashboard/settings` | Paramètres de l'entreprise, marchés, membres | `server/organization`, `actions/account` |
| `/dashboard/guide` | Guide d'utilisation intégré | — |

Les routes HTTP (`/api/copilot`, `/api/integrations/[id]/webhook`, `/auth/confirm`, `/auth/callback`) sont des fichiers **d'une ligne** qui réexportent un gestionnaire du backend :

```ts
// app/api/copilot/route.ts
export { POST } from "@ceo/backend/http/copilot";
```

Le frontend décide **où** une route est exposée, le backend décide **ce qu'elle fait**.

## Comment une page est rendue

```mermaid
sequenceDiagram
  participant N as Navigateur
  participant P as proxy.ts
  participant L as dashboard/layout.tsx
  participant Pg as page.tsx
  participant B as @ceo/backend

  N->>P: GET /dashboard/sales?period=90d&market=…
  P->>B: updateSession() : rafraîchit les cookies Supabase
  P-->>N: redirection vers /login si non connecté
  P->>L: requête autorisée
  L->>B: getAppContext() : utilisateur, entreprise, rôle
  L->>B: loadDimensions() : marchés pour le filtre
  Pg->>B: readFilters() puis loadMetrics()…
  Note over Pg: getPageContext() ajoute traductions et formateurs<br/>(mis en cache : un seul appel par requête)
  Pg-->>N: HTML rendu côté serveur + îlots client (graphiques, filtres)
```

1. **`proxy.ts`** (le nouveau nom du middleware dans Next.js 16) rafraîchit la session via `updateSession()` du backend. Il redirige les visiteurs non connectés vers `/login`, et les personnes déjà connectées de `/login` vers le dashboard.
2. **Le layout du dashboard** construit la barre latérale : menu, sélecteur d'entreprise, rôle, filtres de période et de marché.
3. **La page** lit ses données en appelant directement des fonctions asynchrones du backend. Il n'y a pas d'appel HTTP interne ni d'état de chargement côté client à gérer.

## Server Components d'abord

Toutes les pages sont des **Server Components** : elles s'exécutent sur le serveur, lisent les données et envoient du HTML. Le JavaScript envoyé au navigateur se limite aux composants qui en ont vraiment besoin (`"use client"`) :

| Composant client | Pourquoi il doit tourner dans le navigateur |
| --- | --- |
| `components/charts.tsx` (`TrendChart`) | Recharts : survol, info-bulles, redimensionnement |
| `components/shell.tsx` | Navigation active, filtres qui modifient l'URL, bascule de thème |
| `app/dashboard/copilot/chat.tsx` | Lecture du flux de réponse du Copilot |
| `app/dashboard/integrations/csv-importer.tsx` | Lecture du fichier, aperçu, envoi par lots avec progression |
| Formulaires (`forms.tsx`, `organization-form.tsx`, `login-form.tsx`) | État du formulaire et messages d'erreur (`useActionState`, `useTransition`) |

Les formulaires appellent directement les **Server Actions** du backend (`@ceo/backend/actions/*`). Next.js les transforme en appels réseau, sans route API à écrire.

## Le contexte de page

Le backend fournit le **contexte métier** de la requête (`getAppContext()`) : utilisateur, entreprises accessibles, entreprise active, rôle, droits, langue, date du jour dans le fuseau de l'entreprise.

Le frontend le complète avec ce qui ne sert qu'à l'affichage, dans [`lib/context.ts`](lib/context.ts) :

```ts
export const getPageContext = cache(async () => {
  const ctx = await getAppContext();
  return {
    ...ctx,
    dict: getDictionary(ctx.locale),                                       // textes traduits
    fmt: createFormatter(ctx.locale, ctx.org.base_currency, ctx.org.timezone), // montants, %, dates
  };
});
```

`cache()` (React) garantit **un seul calcul par requête**, même quand le layout et la page l'appellent tous les deux. Le backend reste ainsi indépendant de l'interface : il ne connaît ni les traductions ni la mise en forme.

## Les filtres vivent dans l'URL

La période (`7d`, `30d`, `90d`, `12m`, `mtd`, `ytd`) et le marché sont des **paramètres d'URL** (`?period=90d&market=…`), et non un état React :

- une vue filtrée peut être partagée ou mise en favori ;
- le bouton Précédent du navigateur fonctionne ;
- les pages serveur lisent les filtres directement (`readFilters()` du backend les valide).

`PeriodFilter` met l'URL à jour dans une `transition`, pour que l'interface reste réactive pendant le rendu. Le menu conserve les filtres d'une page à l'autre (`useFilterQuery`).

## Internationalisation FR / EN

Sans bibliothèque externe, en trois éléments :

1. **Dictionnaires typés.** [`lib/i18n/fr.ts`](lib/i18n/fr.ts) est la référence. Son type est dérivé automatiquement (`Widen<typeof fr>`), et [`en.ts`](lib/i18n/en.ts) doit le respecter : **une clé manquante en anglais est une erreur de compilation**.
2. **Choix de la langue.** Le cookie `locale` (bouton FR / EN) a la priorité, puis la langue par défaut de l'entreprise, puis l'en-tête `Accept-Language` du navigateur.
3. **Formatage.** [`lib/format.ts`](lib/format.ts) s'appuie sur l'API `Intl` : montants dans la devise de l'entreprise, format compact au-delà de 10 000 (`12,4 k€` / `€12.4K`), pourcentages, ratios, dates, et horodatages dans le fuseau de l'entreprise. Une valeur manquante s'affiche `—` plutôt que `NaN` ou `0`.

Les libellés avec variables utilisent `interpolate("{rate} confirmées pour un objectif de {target}", {…})`.

## Design system et mode sombre

- **Jetons de couleur** en variables CSS dans [`app/globals.css`](app/globals.css) : fonds, surfaces, bordures, trois niveaux de texte, couleurs d'état (bon / attention / critique) et une **palette de 8 couleurs pour les séries** de graphiques. Ils sont exposés à Tailwind 4 via `@theme inline`, ce qui permet d'écrire `bg-surface`, `text-ink-2`, etc.
- **Mode sombre** piloté par la classe `.dark` sur `<html>`, qui redéfinit chaque jeton. Un petit script, exécuté avant le premier rendu dans `app/layout.tsx`, applique le choix enregistré ou la préférence du système : **pas de flash blanc** au chargement.
- **Couleur de marque par entreprise.** Le layout du dashboard remplace `--brand` par la couleur choisie dans les paramètres. Toute l'interface s'adapte sans autre code.
- Le bouton de thème n'a **aucun état React** : son icône suit la classe `.dark` en CSS, ce qui évite tout décalage entre le rendu serveur et le rendu client.

## Composants

| Fichier | Contenu |
| --- | --- |
| [`components/ui.tsx`](components/ui.tsx) | Composants serveur réutilisables : `PageHeader`, `Card`, `KpiCard` (valeur, variation, progression vers l'objectif), `Delta`, `Badge`, `StatusBadge`, `DataTable` (colonnes typées, pied de tableau), `BarList`, `Waterfall` (cascade de rentabilité), `EmptyState`, `Forbidden` |
| [`components/charts.tsx`](components/charts.tsx) | `TrendChart` : courbes, aires ou barres ; granularité jour / semaine / mois choisie selon la période ; ligne de référence pour les objectifs ; axes et info-bulles formatés dans la langue et la devise |
| [`components/shell.tsx`](components/shell.tsx) | Menu latéral (et version mobile défilante), sélecteur d'entreprise, filtres de période et de marché, langue, thème |
| [`lib/view.ts`](lib/view.ts) | Préparation de l'affichage : variations (relatives pour les montants, en points pour les taux), séries des graphiques, ventilations, légende de période |

## Interactions côté navigateur

**Copilot en streaming.** `chat.tsx` envoie la question à `/api/copilot` et lit la réponse **au fil de l'eau** avec `response.body.getReader()` : le texte s'affiche pendant sa génération. L'identifiant de conversation revient dans l'en-tête `x-conversation-id`. Pour le compte démo partagé, rien n'est enregistré côté serveur : le navigateur renvoie lui-même les 10 derniers messages.

**Import CSV.**

```mermaid
flowchart LR
  F[Fichier CSV] --> P[parseCsv<br/>séparateur détecté]
  P --> G[guessMapping<br/>colonnes FR/EN]
  G --> A[Aperçu + correspondance<br/>ajustable]
  A --> L[Lots de 300 lignes]
  L --> S[Server Action<br/>importOrdersBatch]
  S --> R[Bilan : créées / mises à jour / erreurs]
```

La lecture, la détection des colonnes et l'aperçu se font **dans le navigateur**, avec les fonctions pures de `@ceo/backend/core/integrations`. L'envoi se fait par lots, avec une barre de progression. Le serveur **re-normalise chaque ligne** : il ne fait jamais confiance aux données reçues du client.

**Connexion.** `login-form.tsx` utilise le client Supabase **du navigateur** ([`lib/supabase/client.ts`](lib/supabase/client.ts)) pour l'inscription et la connexion par mot de passe. C'est le seul usage de Supabase côté frontend. Le formulaire gère aussi les retours du lien de confirmation (adresse confirmée, lien expiré) et le renvoi de l'e-mail.

## Authentification et droits d'accès

- **Protection des routes** : `proxy.ts` laisse publiques `/`, `/login`, `/auth/*` et les webhooks (protégés par leur propre secret). Toute autre route exige une session.
- **Affichage selon le rôle** : les pages réservées (rentabilité, trésorerie, intégrations) apparaissent atténuées dans le menu et affichent `Forbidden` aux rôles sans accès financier. Les formulaires d'administration sont en lecture seule pour les non-administrateurs.
- Ces contrôles d'interface ne sont **qu'un confort** : la vraie protection est assurée par le backend (vérification des droits dans chaque Server Action) et par la base (politiques RLS). Un utilisateur qui contournerait l'interface ne lirait rien de plus.

## Chargement et erreurs

- [`app/dashboard/loading.tsx`](app/dashboard/loading.tsx) affiche un squelette (cartes grisées) pendant le rendu d'une page du dashboard, grâce au streaming de React.
- [`app/dashboard/error.tsx`](app/dashboard/error.tsx) intercepte les erreurs d'une page sans casser la navigation et propose de réessayer.
- Les pages qui dépendent d'un service optionnel affichent un message clair : Copilot sans clé LLM, démo sans clé `service_role`, Supabase non configuré.

## Règles de la frontière avec le backend

Vérifiées par `npm run lint` (configuration dans [`eslint.config.mjs`](../eslint.config.mjs)) :

| Interdit dans `frontend/` | Pourquoi |
| --- | --- |
| `import … from "@supabase/supabase-js"` | Les requêtes à la base vivent dans `@ceo/backend/server/*` |
| `ctx.supabase` | Idem : une page ne construit jamais de requête |
| `import … from "openai"` | Le LLM est appelé par le backend uniquement |
| `import … from "../backend/…"` ou `@ceo/backend/src/…` | Le backend s'importe par ses points d'entrée publics |

De plus, tout module `@ceo/backend/server/*` est marqué `server-only` : l'importer dans un composant client fait **échouer le build**.

## Ajouter une page

1. Si la page a besoin de nouvelles données, ajouter la fonction de lecture dans `backend/src/server/` (voir le [README du backend](../backend/README.md#ajouter)).
2. Créer `app/dashboard/<module>/page.tsx` :
   ```tsx
   import { getPageContext } from "@/lib/context";
   import { loadQuelqueChose } from "@ceo/backend/server/<module>";
   import { Card, PageHeader } from "@/components/ui";

   export default async function Page() {
     const ctx = await getPageContext();
     const data = await loadQuelqueChose(ctx);
     return (
       <>
         <PageHeader title={ctx.dict.<module>.title} />
         <Card>{/* ctx.fmt.money(…), ctx.fmt.pct(…) */}</Card>
       </>
     );
   }
   ```
3. Ajouter les libellés dans `lib/i18n/fr.ts`, puis dans `lib/i18n/en.ts` (TypeScript signale toute clé oubliée).
4. Ajouter l'entrée de menu dans `app/dashboard/layout.tsx` et son icône dans `components/shell.tsx`.

## Arborescence

```text
frontend/
├─ app/
│  ├─ layout.tsx               Polices, langue du document, script de thème
│  ├─ globals.css              Jetons de couleur, mode sombre, thème Tailwind
│  ├─ page.tsx                 Page de présentation
│  ├─ login/                   Formulaire de connexion / inscription
│  ├─ onboarding/              Création d'entreprise, accès démo
│  ├─ dashboard/
│  │  ├─ layout.tsx            Barre latérale, filtres, menu selon le rôle
│  │  ├─ loading.tsx  error.tsx
│  │  ├─ page.tsx              Vue d'ensemble
│  │  └─ sales/ profitability/ marketing/ logistics/ inventory/
│  │     cash/ alerts/ copilot/ integrations/ settings/ guide/
│  ├─ api/                     → @ceo/backend/http (Copilot, webhook)
│  └─ auth/                    → @ceo/backend/http (confirmation d'e-mail)
├─ components/                 ui.tsx, charts.tsx, shell.tsx
├─ lib/
│  ├─ context.ts               getPageContext()
│  ├─ i18n/                    fr.ts (référence), en.ts, index.ts
│  ├─ format.ts  view.ts       Formatage Intl, préparation de l'affichage
│  └─ supabase/client.ts       Client d'authentification du navigateur
├─ public/
├─ proxy.ts                    Session et redirections
└─ next.config.ts              Paquet backend, racine du monorepo, .env partagé
```
