import "server-only";
import OpenAI from "openai";

/**
 * Fournisseur LLM : n'importe quelle API compatible OpenAI (Groq par défaut,
 * palier gratuit ; Gemini, OpenRouter, Ollama… en changeant 3 variables).
 */
export function llmConfig() {
  const baseURL = process.env.LLM_BASE_URL;
  const apiKey = process.env.LLM_API_KEY;
  const model = process.env.LLM_MODEL;
  return baseURL && apiKey && model ? { baseURL, apiKey, model } : null;
}

export function createLlmClient() {
  const cfg = llmConfig();
  if (!cfg) return null;
  // Les modèles « à raisonnement » (ex. openai/gpt-oss-*) acceptent un niveau d'effort ;
  // « low » suffit pour reformuler une analyse déjà calculée et garde des réponses rapides.
  const effort = process.env.LLM_REASONING_EFFORT ?? (/gpt-oss/i.test(cfg.model) ? "low" : undefined);
  return {
    client: new OpenAI({ baseURL: cfg.baseURL, apiKey: cfg.apiKey, timeout: 60_000, maxRetries: 1 }),
    model: cfg.model,
    reasoningEffort: effort as "low" | "medium" | "high" | undefined,
  };
}

/** Compte de démonstration partagé : ses conversations ne sont jamais enregistrées. */
export function isSharedDemoUser(email: string | null | undefined): boolean {
  const demo = process.env.DEMO_EMAIL;
  return Boolean(demo && email && demo.toLowerCase() === email.toLowerCase());
}
