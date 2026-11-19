import type { Metadata } from "next";
import { Card, PageHeader } from "@/components/ui";
import { getAppContext } from "@/lib/context";
import { isSharedDemoUser, llmConfig } from "@/lib/llm";
import { CopilotChat, type ChatMessage } from "./chat";

export const metadata: Metadata = { title: "Copilot" };

export default async function CopilotPage() {
  const ctx = await getAppContext();
  const t = ctx.dict.copilot;

  if (!llmConfig()) {
    return (
      <>
        <PageHeader title={t.title} subtitle={t.subtitle} />
        <Card>
          <p className="text-sm text-ink-2">{t.notConfigured}</p>
        </Card>
      </>
    );
  }

  // Reprend la dernière conversation de l'utilisateur (sauf compte démo partagé : rien n'est conservé)
  const { data: conversation } = isSharedDemoUser(ctx.user.email)
    ? { data: null }
    : await ctx.supabase
    .from("copilot_conversations")
    .select("id")
    .eq("organization_id", ctx.org.id)
    .eq("user_id", ctx.user.id)
    .order("updated_at", { ascending: false })
    .limit(1)
    .maybeSingle();
  let messages: ChatMessage[] = [];
  if (conversation) {
    const { data } = await ctx.supabase
      .from("copilot_messages")
      .select("role, content")
      .eq("conversation_id", conversation.id)
      .order("created_at")
      .limit(40);
    messages = (data ?? []) as ChatMessage[];
  }

  return (
    <>
      <PageHeader title={t.title} subtitle={t.subtitle} />
      <CopilotChat key={ctx.org.id} t={t} initialMessages={messages} initialConversationId={conversation?.id ?? null} />
    </>
  );
}
