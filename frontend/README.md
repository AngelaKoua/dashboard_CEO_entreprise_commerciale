# Frontend — `@ceo/frontend`

Interface Next.js 16 du CEO Dashboard : pages, composants, traductions et formatage. Les données, les règles métier et les écritures en base sont dans [`@ceo/backend`](../backend/README.md).

Les commandes se lancent depuis la **racine du dépôt** (`npm run dev`, `npm run build`…), qui lit le fichier `.env` partagé.

## Organisation

| Dossier | Contenu |
|---|---|
| `app/` | Routes App Router. Les pages lisent les données avec `@ceo/backend/server/*` et soumettent les formulaires avec `@ceo/backend/actions/*` |
| `app/api/`, `app/auth/` | Routes HTTP d'**une ligne** qui réexportent un gestionnaire de `@ceo/backend/http/*` |
| `components/` | `ui.tsx` (cartes, tableaux, badges : composants serveur), `charts.tsx` et `shell.tsx` (composants client) |
| `lib/context.ts` | `getPageContext()` : contexte du backend + dictionnaire de la langue + formateurs |
| `lib/i18n/` | Dictionnaires FR / EN. `fr.ts` est la référence : TypeScript vérifie que `en.ts` a les mêmes clés |
| `lib/format.ts`, `lib/view.ts` | Formatage `Intl` (montants, dates, %) et préparation des données pour l'affichage |
| `lib/supabase/client.ts` | Client Supabase **du navigateur**, utilisé seulement pour la connexion et l'inscription |
| `proxy.ts` | Rafraîchit la session (via le backend) et redirige selon l'état de connexion |

## Règles

- Pas d'accès direct à la base : pas d'import de `@supabase/supabase-js`, pas de `ctx.supabase`. Une nouvelle donnée se lit avec une fonction du backend.
- Pas d'appel au LLM depuis le frontend.
- Les textes affichés vivent dans `lib/i18n/` ; les deux langues doivent être renseignées.

`npm run lint` vérifie ces règles.

## Ajouter une page au dashboard

1. Si la page a besoin de nouvelles données, ajouter la fonction de lecture dans `backend/src/server/` (voir le [README du backend](../backend/README.md)).
2. Créer `app/dashboard/<module>/page.tsx` :
   ```tsx
   import { getPageContext } from "@/lib/context";
   import { loadQuelqueChose } from "@ceo/backend/server/<module>";

   export default async function Page() {
     const ctx = await getPageContext();
     const data = await loadQuelqueChose(ctx);
     // ctx.dict : textes traduits, ctx.fmt : formateurs
   }
   ```
3. Ajouter les libellés dans `lib/i18n/fr.ts` et `lib/i18n/en.ts`.
4. Ajouter l'entrée de menu dans `app/dashboard/layout.tsx` et son icône dans `components/shell.tsx`.
