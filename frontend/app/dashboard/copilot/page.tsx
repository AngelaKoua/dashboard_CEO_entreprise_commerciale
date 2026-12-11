import type { Metadata } from "next";
import { Card, PageHeader } from "@/components/ui";
import { getPageContext } from "@/lib/context";
import { loadLatestConversation } from "@ceo/backend/server/copilot";
import { llmConfig } from "@ceo/backend/server/llm";
import { CopilotChat } from "./chat";

export const metadata: Metadata = { title: "Copilot" };

export default async function CopilotPage() {
  const ctx = await getPageContext();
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
  const conversation = await loadLatestConversation(ctx);

  return (
    <>
      <PageHeader title={t.title} subtitle={t.subtitle} />
      <CopilotChat key={ctx.org.id} t={t} initialMessages={conversation.messages} initialConversationId={conversation.id} />
    </>
  );
}
