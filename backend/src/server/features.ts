import "server-only";

/** Bouton « Explorer la démo sans compte » : compte démo partagé configuré (DEMO_EMAIL / DEMO_PASSWORD). */
export function isDemoLoginEnabled(): boolean {
  return Boolean(process.env.DEMO_EMAIL && process.env.DEMO_PASSWORD);
}

/** Accès aux entreprises de démo depuis l'onboarding : nécessite la clé service_role côté serveur. */
export function isDemoAccessAvailable(): boolean {
  return Boolean(process.env.SUPABASE_SERVICE_ROLE_KEY);
}
