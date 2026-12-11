import "server-only";
import type { AppContext } from "./context";
import { isSharedDemoUser } from "./llm";

export interface CopilotMessage {
  role: "user" | "assistant";
  content: string;
}

/**
 * Dernière conversation de l'utilisateur dans l'entreprise active (40 messages au plus).
 * Compte démo partagé : rien n'est conservé, la conversation repart de zéro.
 */
export async function loadLatestConversation(ctx: AppContext): Promise<{ id: string | null; messages: CopilotMessage[] }> {
  if (isSharedDemoUser(ctx.user.email)) return { id: null, messages: [] };

  const { data: conversation } = await ctx.supabase
    .from("copilot_conversations")
    .select("id")
    .eq("organization_id", ctx.org.id)
    .eq("user_id", ctx.user.id)
    .order("updated_at", { ascending: false })
    .limit(1)
    .maybeSingle();
  if (!conversation) return { id: null, messages: [] };

  const { data } = await ctx.supabase
    .from("copilot_messages")
    .select("role, content")
    .eq("conversation_id", conversation.id)
    .order("created_at")
    .limit(40);
  return { id: conversation.id as string, messages: (data ?? []) as CopilotMessage[] };
}
