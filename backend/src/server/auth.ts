import "server-only";
import { createClient, isSupabaseConfigured } from "./supabase";

/** Vrai si un utilisateur est connecté (faux si Supabase n'est pas configuré). */
export async function isSignedIn(): Promise<boolean> {
  if (!isSupabaseConfigured()) return false;
  const supabase = await createClient();
  return Boolean((await supabase.auth.getUser()).data.user);
}

/**
 * État de l'utilisateur à l'onboarding : `null` s'il n'est pas connecté,
 * sinon s'il appartient déjà à au moins une entreprise.
 */
export async function getOnboardingState(): Promise<{ hasOrganization: boolean } | null> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return null;
  const { count } = await supabase
    .from("memberships")
    .select("organization_id", { count: "exact", head: true })
    .eq("user_id", user.id);
  return { hasOrganization: Boolean(count) };
}
