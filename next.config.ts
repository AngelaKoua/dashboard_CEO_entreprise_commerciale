import path from "node:path";
import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Un package.json existe dans un dossier parent : on fixe explicitement la racine du projet.
  turbopack: { root: path.resolve(__dirname) },
};

export default nextConfig;
