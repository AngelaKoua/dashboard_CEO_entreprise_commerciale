# CEO Dashboard

Tableau de bord de pilotage **multi-entreprises** pour les entreprises commerciales : ventes et funnel, rentabilité, marketing, logistique, stock, trésorerie, alertes, intégrations et **Copilot IA**, en français et en anglais.

Le même modèle de données sert un e-commerce à paiement à la livraison, une enseigne de magasins ou un distributeur B2B. Les marchés, devises, canaux, transporteurs, statuts et objectifs sont configurés par chaque entreprise ; rien n'est codé en dur.

> Projet portfolio, refonte complète d'un dashboard réalisé en stage. Toutes les données de démonstration sont fictives.

## Sommaire

- [Fonctionnalités](#fonctionnalités)
- [Architecture](#architecture)
- [Structure du dépôt](#structure-du-dépôt)
- [Démarrer en local](#démarrer-en-local)
- [Variables d'environnement](#variables-denvironnement)
- [Scripts](#scripts)
- [Déploiement (Vercel)](#déploiement-vercel)
- [Qualité et tests](#qualité-et-tests)
- [Documentation](#documentation)

## Fonctionnalités

| Module | Contenu |
|---|---|
| **Vue d'ensemble** | KPI comparés à la période précédente, progression vers l'objectif quotidien, funnel, priorités classées par impact, alertes actives |
| **Ventes & funnel** | Taux de confirmation et de livraison (moyenne glissante sur 7 jours), performance par canal, dernières commandes |
| **Rentabilité** | Cascade du chiffre d'affaires au résultat ; marge de contribution par marché, canal et produit |
| **Marketing** | Dépense, coût par lead, coût par livraison, ROAS par canal |
| **Logistique** | Performance par transporteur, délais, coût par colis, taux de livraison par marché |
| **Stock** | Couverture en jours, ruptures, réapprovisionnements, arrivages |
| **Trésorerie** | Disponible, cash chez les transporteurs, créances par ancienneté, charges |
| **Alertes** | Règles configurables évaluées en temps réel |
| **Intégrations** | Import CSV avec détection des colonnes, webhooks sécurisés, correspondance des statuts, historique des synchronisations |
| **Copilot IA** | Questions en langage naturel. Les chiffres viennent du moteur de KPI, l'IA les explique sans jamais les inventer |
| **Guide d'utilisation** | Aide intégrée à l'application, en français et en anglais |

**Stack :** Next.js 16 (App Router, Server Components, Server Actions) · React 19 · TypeScript · Tailwind CSS 4 · Supabase (PostgreSQL, Auth, RLS) · Recharts · Vitest · LLM compatible OpenAI (Groq, palier gratuit)

## Architecture

Le dépôt est un **monorepo npm** en deux paquets, avec une frontière stricte :

- **`frontend/`** affiche. Pages Next.js, composants, traductions et formatage. Il ne parle jamais directement à la base ni au LLM.
- **`backend/`** décide et stocke. Logique métier, accès aux données, Server Actions, routes HTTP, schéma SQL. Il ne connaît rien de l'interface.

```mermaid
flowchart LR
  U((Navigateur))
  subgraph FE["frontend/ — Next.js"]
    PAGES[Pages et composants]
    ROUTES[Routes HTTP<br/>fichiers d'une ligne]
  end
  subgraph BE["backend/ — @ceo/backend"]
    ACT[actions/<br/>Server Actions]
    HTTP[http/<br/>Copilot, webhook, auth]
    SRV[server/<br/>données, session, LLM]
    CORE[core/<br/>KPI, imports, prompt<br/>fonctions pures]
  end
  DB[(Supabase<br/>PostgreSQL + RLS)]
  LLM[(LLM compatible OpenAI)]

  U --> PAGES
  U --> ROUTES
  PAGES -- lecture --> SRV
  PAGES -- formulaires --> ACT
  ROUTES --> HTTP
  ACT --> SRV
  HTTP --> SRV
  SRV --> CORE
  SRV --> DB
  HTTP --> LLM
```

Les deux paquets forment **une seule application déployée** : Next.js compile le backend avec le frontend (`transpilePackages`). On garde ainsi les Server Components et les Server Actions sans réécrire une API REST, tout en séparant clairement les responsabilités.

**La frontière est vérifiée automatiquement**, et non par simple convention :

| Règle | Vérifiée par |
|---|---|
| Le frontend importe le backend uniquement par ses points d'entrée publics (`@ceo/backend/core/*`, `server/*`, `actions/*`, `http/*`) | ESLint (`no-restricted-imports`) |
| Le frontend n'importe ni `@supabase/supabase-js` ni `openai`, et n'appelle jamais `ctx.supabase` | ESLint |
| Le backend n'importe jamais le frontend | ESLint |
| Le code `server/` ne peut pas se retrouver dans le navigateur | `import "server-only"` (erreur au build) |

Les choix de conception (multi-entreprises par RLS, modèle générique, SQL pour agréger et TypeScript pour décider, Copilot qui ne calcule rien) sont détaillés dans [docs/architecture.md](docs/architecture.md).

## Structure du dépôt

```
ceo-dashboard/
├─ frontend/                    Interface Next.js (@ceo/frontend)
│  ├─ app/                      Routes : pages, layouts, routes HTTP minces
│  │  ├─ page.tsx               Page de présentation publique
│  │  ├─ login/  onboarding/    Connexion, inscription, création d'entreprise
│  │  ├─ dashboard/*            Modules du dashboard et guide d'utilisation
│  │  ├─ api/                   → backend/src/http (Copilot, webhook)
│  │  └─ auth/                  → backend/src/http (confirmation e-mail)
│  ├─ components/               UI serveur (cartes, tableaux) et client (graphiques, filtres)
│  ├─ lib/
│  │  ├─ context.ts             Contexte de page : contexte backend + traductions + formateurs
│  │  ├─ i18n/                  Dictionnaires FR / EN typés
│  │  ├─ format.ts  view.ts     Formatage (Intl) et préparation de l'affichage
│  │  └─ supabase/client.ts     Client d'authentification du navigateur
│  ├─ proxy.ts                  Session et redirections (remplace le middleware)
│  └─ next.config.ts
│
├─ backend/                     Logique et données (@ceo/backend)
│  ├─ src/
│  │  ├─ core/                  Fonctions pures, sans I/O, testées, utilisables partout
│  │  │  ├─ kpi/                Métriques, objectifs, goulots, alertes
│  │  │  ├─ integrations/       Lecture CSV, normalisation des commandes
│  │  │  ├─ copilot/            Prompt système
│  │  │  └─ dates.ts  locale.ts
│  │  ├─ server/                Accès aux données et services (server-only)
│  │  │  ├─ context.ts          Utilisateur, entreprise active, rôle, droits
│  │  │  ├─ data.ts             Lectures du dashboard (RPC Supabase)
│  │  │  ├─ auth.ts  session.ts Authentification et session
│  │  │  ├─ organization.ts  integrations.ts  copilot.ts
│  │  │  ├─ ingest.ts           Écriture des commandes importées
│  │  │  ├─ llm.ts  copilot-snapshot.ts
│  │  │  └─ supabase.ts  features.ts
│  │  ├─ actions/               Server Actions appelées par les formulaires
│  │  └─ http/                  Gestionnaires des routes HTTP
│  ├─ supabase/                 Base de données
│  │  ├─ migrations/            Schéma, vues, RLS, RPC, droits API
│  │  ├─ seed/                  Générateur de données de démo
│  │  └─ install.sql            Installation complète (généré)
│  └─ scripts/                  install.sql, compte démo
│
├─ docs/                        Architecture, exemple d'import CSV
├─ .github/workflows/ci.yml     Lint, typecheck, tests, build
├─ .env.example                 Modèle de configuration (un seul .env, à la racine)
└─ package.json                 Espaces de travail npm et scripts communs
```

## Démarrer en local

Prérequis : **Node.js 20.12 ou plus récent** (la CI utilise Node 24) et un projet [Supabase](https://supabase.com) gratuit.

1. **Base de données.** Suivre [backend/supabase/README.md](backend/supabase/README.md) : exécuter `install.sql` dans l'éditeur SQL de Supabase, puis générer les données de démo.
2. **Configuration.** À la racine du dépôt :
   ```bash
   cp .env.example .env         # puis renseigner les clés (voir ci-dessous)
   ```
3. **Installation et lancement**, toujours depuis la racine :
   ```bash
   npm install                  # installe frontend/ et backend/ en une fois
   npm run dev                  # http://localhost:3000
   ```
4. **Compte démo (optionnel).** Il affiche le bouton « Explorer la démo sans compte » sur la page de connexion.
   ```bash
   npm run demo:user
   ```

## Variables d'environnement

Un **seul fichier `.env`, à la racine**, sert au frontend et aux scripts du backend.

| Variable | Requise | Rôle |
|---|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | oui | URL du projet Supabase (*Project Settings → API*) |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | oui | Clé publique `anon` |
| `SUPABASE_SERVICE_ROLE_KEY` | pour les webhooks et la démo | Clé `service_role`. **Côté serveur uniquement**, ne jamais la préfixer par `NEXT_PUBLIC_` |
| `LLM_BASE_URL`, `LLM_API_KEY`, `LLM_MODEL` | pour le Copilot | N'importe quelle API compatible OpenAI (Groq par défaut, palier gratuit) |
| `LLM_REASONING_EFFORT` | non | `low`, `medium` ou `high` pour les modèles à raisonnement |
| `DEMO_EMAIL`, `DEMO_PASSWORD` | non | Compte démo partagé (bouton « Explorer la démo ») |

## Scripts

À lancer depuis la racine du dépôt.

| Commande | Rôle |
|---|---|
| `npm run dev` | Serveur de développement (frontend + backend) |
| `npm run build` / `npm start` | Build de production et serveur |
| `npm test` | Tests unitaires du backend (KPI, imports, prompt du Copilot) |
| `npm run typecheck` | Vérification TypeScript des deux paquets |
| `npm run lint` | ESLint, règles de frontière comprises |
| `npm run db:build` | Régénère `backend/supabase/install.sql` à partir des migrations |
| `npm run demo:user` | Crée ou réinitialise le compte démo (accès Analyste) |

## Déploiement (Vercel)

1. Importer le dépôt dans Vercel et choisir **`frontend`** comme *Root Directory*. Vercel détecte les espaces de travail npm et installe tout le monorepo ; l'option *Include files outside the Root Directory* doit rester activée (c'est le cas par défaut).
2. Renseigner les variables d'environnement ci-dessus dans *Settings → Environment Variables*.
3. Dans Supabase, aller dans **Authentication → URL Configuration** :
   - mettre l'URL Vercel dans *Site URL* ;
   - ajouter `https://<domaine>/auth/confirm` dans *Redirect URLs*, en gardant `http://localhost:3000/**` pour le développement.
4. Recommandé : **Authentication → Emails → Confirm signup**, remplacer le lien par
   `<a href="{{ .RedirectTo }}?token_hash={{ .TokenHash }}&type=email">Confirmer mon adresse</a>`.
   Le lien est alors vérifié côté serveur et fonctionne même s'il est ouvert sur un autre appareil que celui de l'inscription.
5. Recommandé pour la démo publique :
   - **Authentication → Providers → Email** : activer *Secure password change*, pour empêcher un visiteur de changer le mot de passe du compte partagé ;
   - relancer `npm run demo:user` en cas de besoin, ce qui réinitialise le mot de passe.

## Qualité et tests

La CI GitHub Actions ([.github/workflows/ci.yml](.github/workflows/ci.yml)) exécute à chaque push : lint (frontière comprise), vérification TypeScript, tests, build de production, et vérifie que `install.sql` est à jour.

| Suite | Contenu |
|---|---|
| `backend/src/core/kpi/kpi.test.ts` | Dates et périodes, métriques dérivées, séries, objectifs, goulots, alertes |
| `backend/src/core/integrations/integrations.test.ts` | CSV (guillemets, BOM, multilignes), détection des colonnes, montants FR/EN, dates, statuts |
| `backend/src/core/copilot/prompt.test.ts` | Règles du prompt, masquage des données financières |

## Documentation

- [docs/architecture.md](docs/architecture.md) : choix de conception, flux d'import, Copilot
- [frontend/README.md](frontend/README.md) : organisation de l'interface, ajouter une page
- [backend/README.md](backend/README.md) : couches du backend, ajouter une donnée ou une action
- [backend/supabase/README.md](backend/supabase/README.md) : modèle de données, installation de la base, données de démo
