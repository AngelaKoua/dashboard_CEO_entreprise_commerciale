import fs from "node:fs";
import path from "node:path";
import { parseEnv } from "node:util";
import type { NextConfig } from "next";

// Racine du monorepo : contient backend/, frontend/ et le fichier .env partagé.
const repoRoot = path.resolve(__dirname, "..");

/**
 * Charge les fichiers .env de la racine, partagés avec les scripts du backend.
 * Même ordre de priorité que Next.js ; une variable déjà définie (plateforme
 * d'hébergement, .env placé dans frontend/) n'est jamais écrasée.
 */
function loadRootEnv() {
  const mode = process.env.NODE_ENV === "production" ? "production" : "development";
  for (const name of [`.env.${mode}.local`, ".env.local", `.env.${mode}`, ".env"]) {
    const file = path.join(repoRoot, name);
    if (!fs.existsSync(file)) continue;
    for (const [key, value] of Object.entries(parseEnv(fs.readFileSync(file, "utf8")))) {
      if (process.env[key] === undefined) process.env[key] = value;
    }
  }
}
loadRootEnv();

// Chargées ici, après le démarrage de Next.js, les variables NEXT_PUBLIC_* ne seraient pas
// intégrées au code navigateur : on les déclare explicitement pour qu'elles le soient.
const publicEnv = Object.fromEntries(
  Object.entries(process.env).filter((entry): entry is [string, string] => entry[0].startsWith("NEXT_PUBLIC_") && entry[1] !== undefined),
);

const nextConfig: NextConfig = {
  env: publicEnv,
  // Le paquet @ceo/backend est publié en TypeScript : Next.js le compile avec l'application.
  transpilePackages: ["@ceo/backend"],
  // Turbopack doit voir tout le monorepo pour résoudre backend/ (un package.json existe
  // aussi plus haut sur le disque : on fixe donc la racine explicitement).
  turbopack: { root: repoRoot },
  outputFileTracingRoot: repoRoot,
};

export default nextConfig;
