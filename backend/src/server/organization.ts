import "server-only";
import type { AppContext, OrgRole } from "./context";

export interface MemberRow {
  user_id: string;
  role: OrgRole;
  created_at: string;
  profile: { email: string | null; full_name: string | null } | null;
}

/** Membres de l'entreprise active, du plus ancien au plus récent. */
export async function loadMembers(ctx: AppContext): Promise<MemberRow[]> {
  const { data } = await ctx.supabase
    .from("memberships")
    .select("user_id, role, created_at, profile:profiles(email, full_name)")
    .eq("organization_id", ctx.org.id)
    .order("created_at");
  return (data ?? []) as unknown as MemberRow[];
}
