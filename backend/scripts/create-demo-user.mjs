// Crée (ou met à jour) le compte de démonstration partagé et lui donne un accès
// Analyste (lecture seule complète) aux entreprises de démo.
//
//   npm run demo:user     (depuis la racine du dépôt)
//
// Lit .env / .env.local à la racine du dépôt : NEXT_PUBLIC_SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY,
// DEMO_EMAIL, DEMO_PASSWORD. Le bouton « Explorer la démo sans compte » de la page
// de connexion apparaît dès que DEMO_EMAIL et DEMO_PASSWORD sont renseignés.
import fs from "node:fs";
import path from "node:path";
import { createClient } from "@supabase/supabase-js";

const repoRoot = path.join(import.meta.dirname, "..", "..");
for (const name of [".env", ".env.local"]) {
  const file = path.join(repoRoot, name);
  if (fs.existsSync(file)) process.loadEnvFile(file);
}

const { NEXT_PUBLIC_SUPABASE_URL: url, SUPABASE_SERVICE_ROLE_KEY: key, DEMO_EMAIL: email, DEMO_PASSWORD: password } = process.env;
if (!url || !key || !email || !password) {
  console.error("Variables manquantes : NEXT_PUBLIC_SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, DEMO_EMAIL, DEMO_PASSWORD");
  process.exit(1);
}

const admin = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });

// 1. Compte (confirmé d'office, mot de passe réinitialisé s'il existe déjà)
let userId;
const { data: created, error: createError } = await admin.auth.admin.createUser({
  email,
  password,
  email_confirm: true,
  user_metadata: { full_name: "Demo" },
});
if (created?.user) {
  userId = created.user.id;
  console.log("Compte démo créé :", email);
} else {
  const { data: list, error } = await admin.auth.admin.listUsers({ perPage: 1000 });
  if (error) throw error;
  const existing = list.users.find((u) => u.email?.toLowerCase() === email.toLowerCase());
  if (!existing) throw createError;
  userId = existing.id;
  await admin.auth.admin.updateUserById(userId, { password, email_confirm: true });
  console.log("Compte démo existant mis à jour :", email);
}

// 2. Profil (normalement créé par trigger) puis accès Analyste aux entreprises de démo
await admin.from("profiles").upsert({ id: userId, email, full_name: "Demo" }, { onConflict: "id" });
const { data: orgs, error: orgError } = await admin.from("organizations").select("id, name").eq("is_demo", true);
if (orgError) throw orgError;
if (!orgs.length) {
  console.error("Aucune entreprise de démo : exécutez d'abord private.seed_demo_organization(...) dans Supabase.");
  process.exit(1);
}
const { error: memberError } = await admin
  .from("memberships")
  .upsert(orgs.map((o) => ({ organization_id: o.id, user_id: userId, role: "analyst" })), { onConflict: "organization_id,user_id" });
if (memberError) throw memberError;
console.log(`Accès analyste accordé à : ${orgs.map((o) => o.name).join(", ")}`);
