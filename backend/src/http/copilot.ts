import { NextResponse, type NextRequest } from "next/server";
import { getAppContext } from "../server/context";
import { buildSystemPrompt } from "../core/copilot/prompt";
import { buildCopilotSnapshot } from "../server/copilot-snapshot";
import { createLlmClient, isSharedDemoUser } from "../server/llm";

const MAX_MESSAGE = 2000;
const HISTORY = 10;

/**
 * POST { message, conversationId? } → réponse du Copilot en streaming (texte brut).
 * L'en-tête x-conversation-id renvoie l'identifiant de la conversation.
 */
export async function POST(request: NextRequest) {
  const ctx = await getAppContext();
  const llm = createLlmClient();
  if (!llm) return NextResponse.json({ error: "not_configured" }, { status: 503 });

  let body: { message?: unknown; conversationId?: unknown; history?: unknown };
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "invalid_json" }, { status: 400 });
  }
  const message = typeof body.message === "string" ? body.message.trim() : "";
  if (!message || message.length > MAX_MESSAGE) return NextResponse.json({ error: "invalid_message" }, { status: 400 });

  // Compte démo partagé : historique fourni par le navigateur, rien n'est enregistré
  // (sinon chaque visiteur verrait les conversations des autres).
  const ephemeral = isSharedDemoUser(ctx.user.email);
  let conversationId: string | null = null;
  let history: { role: "user" | "assistant"; content: string }[] = [];

  if (ephemeral) {
    history = (Array.isArray(body.history) ? body.history : [])
      .filter(
        (m): m is { role: "user" | "assistant"; content: string } =>
          !!m && (m.role === "user" || m.role === "assistant") && typeof m.content === "string",
      )
      .slice(-HISTORY)
      .map((m) => ({ role: m.role, content: m.content.slice(0, 4000) }));
  } else {
    // Conversation : existante (RLS : uniquement les siennes) ou nouvelle
    conversationId = typeof body.conversationId === "string" ? body.conversationId : null;
    if (conversationId) {
      const { data } = await ctx.supabase
        .from("copilot_conversations")
        .select("id")
        .eq("id", conversationId)
        .eq("organization_id", ctx.org.id)
        .maybeSingle();
      if (!data) conversationId = null;
    }
    if (!conversationId) {
      const { data, error } = await ctx.supabase
        .from("copilot_conversations")
        .insert({ organization_id: ctx.org.id, user_id: ctx.user.id, title: message.slice(0, 80) })
        .select("id")
        .single();
      if (error) return NextResponse.json({ error: error.message }, { status: 500 });
      conversationId = data.id as string;
    }

    const { data: past } = await ctx.supabase
      .from("copilot_messages")
      .select("role, content")
      .eq("conversation_id", conversationId)
      .order("created_at", { ascending: false })
      .limit(HISTORY);
    history = ((past ?? []) as typeof history).reverse();

    await ctx.supabase
      .from("copilot_messages")
      .insert({ conversation_id: conversationId, organization_id: ctx.org.id, role: "user", content: message });
  }

  const snapshot = await buildCopilotSnapshot(ctx);
  const system = buildSystemPrompt({
    locale: ctx.locale,
    companyName: ctx.org.name,
    canSeeFinancials: ctx.canSeeFinancials,
    snapshot,
  });

  let completion;
  try {
    completion = await llm.client.chat.completions.create({
      model: llm.model,
      stream: true,
      temperature: 0.3,
      // Marge pour les tokens de raisonnement des modèles qui en produisent
      max_tokens: 2000,
      ...(llm.reasoningEffort ? { reasoning_effort: llm.reasoningEffort } : {}),
      messages: [
        { role: "system", content: system },
        ...history,
        { role: "user", content: message },
      ],
    });
  } catch (e) {
    const msg = e instanceof Error ? e.message : "llm_error";
    return NextResponse.json({ error: msg }, { status: 502 });
  }

  const encoder = new TextEncoder();
  const supabase = ctx.supabase;
  const orgId = ctx.org.id;
  const model = llm.model;
  const stream = new ReadableStream<Uint8Array>({
    async start(controller) {
      let answer = "";
      try {
        for await (const chunk of completion) {
          const delta = chunk.choices[0]?.delta?.content ?? "";
          if (delta) {
            answer += delta;
            controller.enqueue(encoder.encode(delta));
          }
        }
      } catch (e) {
        const msg = `\n\n[${e instanceof Error ? e.message : "stream_error"}]`;
        answer += msg;
        controller.enqueue(encoder.encode(msg));
      } finally {
        if (answer.trim() && conversationId) {
          await supabase
            .from("copilot_messages")
            .insert({ conversation_id: conversationId, organization_id: orgId, role: "assistant", content: answer, model });
          await supabase.from("copilot_conversations").update({ updated_at: new Date().toISOString() }).eq("id", conversationId);
        }
        controller.close();
      }
    },
  });

  return new Response(stream, {
    headers: {
      "content-type": "text/plain; charset=utf-8",
      "cache-control": "no-store",
      "x-conversation-id": conversationId ?? "",
    },
  });
}
