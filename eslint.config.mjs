import { defineConfig, globalIgnores } from "eslint/config";
import nextVitals from "eslint-config-next/core-web-vitals";
import nextTs from "eslint-config-next/typescript";

const eslintConfig = defineConfig([
  ...nextVitals,
  ...nextTs,
  { settings: { next: { rootDir: "frontend/" } } },

  // Frontière frontend → backend : le frontend affiche, le backend lit et écrit les données.
  {
    files: ["frontend/**/*.{ts,tsx}"],
    rules: {
      "no-restricted-imports": [
        "error",
        {
          paths: [
            { name: "@supabase/supabase-js", message: "L'accès aux données passe par @ceo/backend/server/*." },
            { name: "openai", message: "Les appels au LLM passent par @ceo/backend." },
          ],
          patterns: [
            { regex: "^\\.{1,2}/(.*/)?backend/", message: "Importer le backend via le paquet @ceo/backend." },
            { group: ["@ceo/backend/src/*"], message: "Utiliser les points d'entrée publics : @ceo/backend/{core,server,actions,http}/…" },
          ],
        },
      ],
      "no-restricted-properties": [
        "error",
        { object: "ctx", property: "supabase", message: "Les requêtes à la base vivent dans @ceo/backend/server/*." },
      ],
    },
  },

  // Le backend ne dépend jamais du frontend.
  {
    files: ["backend/**/*.ts"],
    rules: {
      "no-restricted-imports": [
        "error",
        {
          patterns: [
            { group: ["@/*", "@ceo/frontend", "@ceo/frontend/*"], message: "Le backend ne dépend jamais du frontend." },
            { regex: "^\\.{1,2}/(.*/)?frontend/", message: "Le backend ne dépend jamais du frontend." },
          ],
        },
      ],
    },
  },

  globalIgnores(["**/.next/**", "**/out/**", "**/build/**", "**/next-env.d.ts"]),
]);

export default eslintConfig;
