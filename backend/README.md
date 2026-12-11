# Backend — `@ceo/backend`

Logique métier, accès aux données, Server Actions, routes HTTP et base de données du CEO Dashboard. Le paquet est écrit en TypeScript et compilé par Next.js avec le [frontend](../frontend/README.md) : une seule application déployée, deux responsabilités séparées.

## Couches

Chaque couche ne dépend que de celles du dessous.

| Point d'entrée | Dossier | Rôle | Utilisable depuis |
|---|---|---|---|
| `@ceo/backend/http/*` | `src/http/` | Gestionnaires des routes HTTP : Copilot (streaming), webhook d'intégration, confirmation d'e-mail | fichiers `route.ts` du frontend |
| `@ceo/backend/actions/*` | `src/actions/` | Server Actions (`"use server"`) : compte, langue, entreprise, imports | formulaires du frontend, y compris les composants client |
| `@ceo/backend/server/*` | `src/server/` | Session et contexte, lectures Supabase, ingestion, LLM. Marqué `server-only` | composants serveur du frontend |
| `@ceo/backend/core/*` | `src/core/` | Fonctions **pures**, sans I/O : KPI, normalisation des imports, prompt, dates, langues | partout, navigateur compris |

`server/session.ts` est la seule exception à `server-only` : le proxy Next.js l'appelle hors de la couche React Server.

Le backend ne dépend jamais du frontend : pas de textes traduits, pas de composants (règle vérifiée par `npm run lint`).

## Base de données

[`supabase/`](supabase/README.md) contient le schéma (migrations), les politiques RLS, les fonctions d'agrégation et le générateur de données de démo. Les autorisations sont appliquées **par la base** : même une requête oubliée côté code ne peut pas lire les données d'une autre entreprise.

## Tests

```bash
npm test            # depuis la racine : tests Vitest de src/core/
```

La logique testée est volontairement concentrée dans `src/core/`, sans base ni réseau.

## Ajouter…

**Une lecture de données.** Créer ou compléter un module de `src/server/` qui prend le contexte et interroge Supabase :

```ts
import "server-only";
import type { AppContext } from "./context";

export async function loadQuelqueChose(ctx: AppContext) {
  const { data } = await ctx.supabase.from("…").select("…").eq("organization_id", ctx.org.id);
  return data ?? [];
}
```

**Une écriture.** Ajouter une Server Action dans `src/actions/` : vérifier les droits avec `getAppContext()` (`ctx.isAdmin`, `ctx.canWrite`…), écrire, puis `revalidatePath(…)`.

**Un calcul.** Écrire une fonction pure dans `src/core/` avec ses tests (`*.test.ts`), puis l'appeler depuis `src/server/`.

**Une route HTTP.** Écrire le gestionnaire dans `src/http/`, puis l'exposer côté frontend avec un fichier d'une ligne, par exemple `frontend/app/api/<nom>/route.ts` :

```ts
export { POST } from "@ceo/backend/http/<nom>";
```

## Scripts

Depuis la racine du dépôt :

| Commande | Rôle |
|---|---|
| `npm run db:build` | Régénère `supabase/install.sql` à partir des migrations |
| `npm run demo:user` | Crée ou réinitialise le compte démo partagé (accès Analyste aux entreprises de démo) |
