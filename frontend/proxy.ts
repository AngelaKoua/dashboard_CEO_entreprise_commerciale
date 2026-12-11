import { updateSession } from "@ceo/backend/server/session";
import { NextResponse, type NextRequest } from "next/server";

// "/" : page de présentation publique ; webhooks : authentifiés par leur propre secret
const PUBLIC_PATHS = ["/login", "/auth", "/api/integrations"];

/**
 * Rafraîchit la session (backend) puis redirige selon l'état de connexion.
 * Contrôle « optimiste » : l'autorisation réelle est assurée par la RLS côté base
 * et par les vérifications de rôle côté serveur.
 */
export async function proxy(request: NextRequest) {
  if (!process.env.NEXT_PUBLIC_SUPABASE_URL || !process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY) {
    return NextResponse.next();
  }

  // Lien e-mail renvoyé sur la racine (URL de redirection non autorisée → « Site URL » de Supabase) :
  // on le transmet à la route de confirmation plutôt que de l'ignorer.
  const sp = request.nextUrl.searchParams;
  if (request.nextUrl.pathname === "/" && (sp.has("code") || sp.has("token_hash") || sp.has("error_code"))) {
    const url = request.nextUrl.clone();
    url.pathname = "/auth/confirm";
    return NextResponse.redirect(url);
  }

  const { response, user } = await updateSession(request);

  const path = request.nextUrl.pathname;
  const isPublic = path === "/" || PUBLIC_PATHS.some((p) => path === p || path.startsWith(`${p}/`));

  if (!user && !isPublic) {
    const url = request.nextUrl.clone();
    url.pathname = "/login";
    url.search = "";
    return NextResponse.redirect(url);
  }

  if (user && path === "/login") {
    const url = request.nextUrl.clone();
    url.pathname = "/dashboard";
    url.search = "";
    return NextResponse.redirect(url);
  }

  return response;
}

export const config = {
  matcher: ["/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp|ico)$).*)"],
};
