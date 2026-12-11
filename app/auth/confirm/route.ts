import type { EmailOtpType } from "@supabase/supabase-js";
import { NextResponse, type NextRequest } from "next/server";
import { createClient } from "@/lib/supabase/server";

const OTP_TYPES: EmailOtpType[] = ["signup", "invite", "magiclink", "recovery", "email_change", "email"];

function isOtpType(value: string | null): value is EmailOtpType {
  return OTP_TYPES.includes(value as EmailOtpType);
}

/** N'accepte qu'un chemin interne (évite les redirections ouvertes). */
function safeNext(value: string | null): string {
  return value && value.startsWith("/") && !value.startsWith("//") ? value : "/dashboard";
}

function toLogin(request: NextRequest, notice: "confirmed" | "link_expired" | "link_invalid") {
  const url = new URL("/login", request.url);
  url.searchParams.set("auth", notice);
  return NextResponse.redirect(url);
}

/**
 * Retour des liens envoyés par e-mail (confirmation d'inscription, lien magique, réinitialisation…).
 *
 * Deux formats sont acceptés :
 * - `?token_hash=…&type=…` : modèle d'e-mail recommandé. Vérifié côté serveur, il fonctionne
 *   quel que soit le navigateur ou l'appareil sur lequel le lien est ouvert ;
 * - `?code=…` : modèle par défaut de Supabase (flux PKCE). L'échange exige le « code verifier »
 *   stocké dans le navigateur qui a créé le compte.
 */
export async function GET(request: NextRequest) {
  const { searchParams } = request.nextUrl;
  const next = safeNext(searchParams.get("next"));
  const tokenHash = searchParams.get("token_hash");
  const type = searchParams.get("type");
  const code = searchParams.get("code");

  if (tokenHash && isOtpType(type)) {
    const supabase = await createClient();
    const { error } = await supabase.auth.verifyOtp({ type, token_hash: tokenHash });
    if (!error) return NextResponse.redirect(new URL(next, request.url));
    return toLogin(request, error.code === "otp_expired" ? "link_expired" : "link_invalid");
  }

  if (code) {
    const supabase = await createClient();
    const { error } = await supabase.auth.exchangeCodeForSession(code);
    if (!error) return NextResponse.redirect(new URL(next, request.url));
    // Supabase a déjà validé l'adresse avant de rediriger ici : seul l'échange a échoué
    // (lien ouvert dans un autre navigateur ou sur un autre appareil). Il suffit de se connecter.
    return toLogin(request, "confirmed");
  }

  // Erreur transmise par Supabase (lien expiré, déjà utilisé…)
  return toLogin(request, searchParams.get("error_code") === "otp_expired" ? "link_expired" : "link_invalid");
}
