# CEO Dashboard

Tableau de bord de pilotage **multi-entreprises** pour les entreprises commerciales : ventes et funnel, rentabilité, marketing, logistique, stock, trésorerie, alertes, intégrations et **Copilot IA**, en français et en anglais.

Le même modèle de données sert un e-commerce à paiement à la livraison, une enseigne de magasins ou un distributeur B2B. Les marchés, devises, canaux, transporteurs, statuts et objectifs sont configurés par chaque entreprise ; rien n'est codé en dur.

> Projet portfolio, refonte complète d'un dashboard réalisé en stage. Toutes les données de démonstration sont fictives.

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

## Stack

**Next.js 16** (App Router, Server Components, Server Actions) · **React 19** · **TypeScript** · **Tailwind CSS 4** · **Supabase** (PostgreSQL, Auth, RLS) · **Recharts** · **Vitest** · LLM compatible OpenAI (**Groq**, palier gratuit)

L'architecture et les choix de conception sont détaillés dans [docs/architecture.md](docs/architecture.md), le modèle de données dans [supabase/README.md](supabase/README.md).

## Démarrer en local

1. **Base de données.** Créer un projet [Supabase](https://supabase.com), puis suivre [supabase/README.md](supabase/README.md) : exécuter `install.sql`, générer les données de démo.
2. **Variables d'environnement.**
   ```bash
   cp .env.example .env.local   # clés Supabase, clé Groq, compte démo (optionnel)
   ```
3. **Application.**
   ```bash
   npm install
   npm run dev                  # http://localhost:3000
   ```
4. **Compte démo (optionnel).** Il affiche le bouton « Explorer la démo sans compte » sur la page de connexion.
   ```bash
   node scripts/create-demo-user.mjs
   ```

## Déploiement (Vercel)

1. Importer le dépôt dans Vercel.
2. Renseigner les variables de `.env.example`. `SUPABASE_SERVICE_ROLE_KEY` reste **côté serveur uniquement** : elle ne commence pas par `NEXT_PUBLIC_`.
3. Dans Supabase, aller dans **Authentication → URL Configuration** :
   - mettre l'URL Vercel dans *Site URL* ;
   - ajouter `https://<domaine>/auth/confirm` dans *Redirect URLs* (garder `http://localhost:3000/**` pour le développement).
   - Recommandé : **Authentication → Emails → Confirm signup**, remplacer le lien par
     `<a href="{{ .RedirectTo }}?token_hash={{ .TokenHash }}&type=email">Confirmer mon adresse</a>`.
     Le lien est alors vérifié côté serveur et fonctionne même s'il est ouvert dans un autre navigateur ou sur un autre appareil que celui de l'inscription.
4. Recommandé pour la démo publique, dans Supabase :
   - **Authentication → Providers → Email** : activer *Secure password change*, pour empêcher un visiteur de changer le mot de passe du compte partagé ;
   - relancer `create-demo-user.mjs` en cas de besoin, ce qui réinitialise le mot de passe.

## Scripts

| Commande | Rôle |
|---|---|
| `npm run dev` | Serveur de développement |
| `npm test` | Tests unitaires (moteur de KPI, normalisation des imports, prompt du Copilot) |
| `npm run typecheck` | Vérification TypeScript |
| `npm run lint` | ESLint |
| `node scripts/build-install-sql.mjs` | Régénère `supabase/install.sql` à partir des migrations |
| `node scripts/create-demo-user.mjs` | Crée ou réinitialise le compte démo (accès Analyste) |

La CI GitHub Actions ([.github/workflows/ci.yml](.github/workflows/ci.yml)) exécute le lint, la vérification TypeScript, les tests et le build, et vérifie que `install.sql` est à jour.

## Structure

```
app/
  page.tsx               Page de présentation publique
  login/, onboarding/    Authentification, création d'entreprise, accès démo
  dashboard/*            Modules du dashboard
  api/copilot            Copilot (streaming)
  api/integrations/[id]/webhook   Réception de commandes externes
components/              UI serveur (cartes, tableaux, barres) et client (graphiques, filtres)
lib/
  kpi/                   Moteur de KPI pur et testé
  integrations/          Lecture CSV, normalisation (testées), ingestion, actions
  copilot/               Snapshot déterministe et prompt système
  i18n/                  Dictionnaires FR / EN typés
  data.ts, context.ts    Accès aux données, contexte utilisateur / entreprise / rôle
supabase/
  migrations/            Schéma, vues, RLS, RPC, droits API
  seed/                  Générateur de données de démo
  install.sql            Installation complète (généré)
```
