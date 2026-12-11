// Génère supabase/install.sql : réinitialisation + toutes les migrations + fonctions de démo,
// en un seul fichier à coller dans l'éditeur SQL de Supabase.
//   npm run db:build     (depuis la racine du dépôt)
//
// Le résultat doit être identique octet pour octet sur tous les systèmes (la CI le
// régénère sous Linux et le compare au fichier commité) : les chemins écrits dans le
// fichier utilisent toujours « / », et les fins de ligne sont normalisées en LF.
import fs from "node:fs";
import path from "node:path";

const root = path.join(import.meta.dirname, "..", "supabase");
const migrations = fs
  .readdirSync(path.join(root, "migrations"))
  .filter((f) => f.endsWith(".sql"))
  .sort()
  .map((f) => `migrations/${f}`);
const parts = ["reset.sql", ...migrations, "seed/demo_profiles.sql", "seed/demo_generator.sql"];

const header = `-- =============================================================================
-- CEO Dashboard — installation complète (fichier généré, ne pas modifier)
-- Source : ${parts.join(", ")}
-- ⚠️ Commence par supprimer les tables existantes du dashboard (reset.sql).
-- Ensuite, générer les données de démo (une requête à la fois) :
--   select private.seed_demo_organization('ecommerce_cod');
--   select private.seed_demo_organization('retail');
--   select private.seed_demo_organization('b2b');
-- =============================================================================
`;

const body = parts
  .map((p) => `\n-- >>>>>>>>>>>>>>>> ${p}\n${fs.readFileSync(path.join(root, p), "utf8").replace(/\r\n/g, "\n")}`)
  .join("\n");

fs.writeFileSync(path.join(root, "install.sql"), header + body);
console.log(`backend/supabase/install.sql (${parts.length} fichiers)`);
