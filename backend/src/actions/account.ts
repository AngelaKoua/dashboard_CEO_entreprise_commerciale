"use server";

import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { revalidatePath } from "next/cache";
import { getAppContext, ORG_COOKIE } from "../server/context";
import { isLocale, LOCALE_COOKIE } from "../core/locale";
import { createAdminClient, createClient } from "../server/supabase";

const YEAR = 60 * 60 * 24 * 365;

export async function switchOrganization(formData: FormData) {
  const orgId = String(formData.get("orgId") ?? "");
  const ctx = await getAppContext();
  // N'accepte qu'une organisation dont l'utilisateur est membre
  if (ctx.memberships.some((m) => m.organization.id === orgId)) {
    (await cookies()).set(ORG_COOKIE, orgId, { path: "/", maxAge: YEAR, sameSite: "lax" });
  }
  redirect("/dashboard");
}

export async function setLocale(formData: FormData) {
  const locale = formData.get("locale");
  if (isLocale(locale)) {
    (await cookies()).set(LOCALE_COOKIE, locale, { path: "/", maxAge: YEAR, sameSite: "lax" });
  }
  revalidatePath("/", "layout");
}

export async function signOut() {
  const supabase = await createClient();
  await supabase.auth.signOut();
  (await cookies()).delete(ORG_COOKIE);
  redirect("/login");
}

export interface ActionState {
  error?: string;
  ok?: boolean;
}

/** Connexion au compte de démonstration partagé (variables DEMO_EMAIL / DEMO_PASSWORD). */
export async function signInDemo(): Promise<ActionState> {
  const email = process.env.DEMO_EMAIL;
  const password = process.env.DEMO_PASSWORD;
  if (!email || !password) return { error: "demo_not_configured" };
  const supabase = await createClient();
  const { error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) return { error: error.message };
  redirect("/dashboard");
}

function slugify(value: string): string {
  return value
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 48);
}

export async function createOrganization(_: ActionState, formData: FormData): Promise<ActionState> {
  const name = String(formData.get("name") ?? "").trim();
  const slug = slugify(String(formData.get("slug") || name));
  const currency = String(formData.get("currency") ?? "EUR").toUpperCase();
  const timezone = String(formData.get("timezone") ?? "Europe/Paris");
  const industry = String(formData.get("industry") ?? "other");
  const locale = String(formData.get("locale") ?? "fr");
  if (!name || !slug) return { error: "Nom requis / Name required" };

  const supabase = await createClient();
  const { data, error } = await supabase.rpc("create_organization", {
    p_name: name,
    p_slug: slug,
    p_base_currency: currency,
    p_timezone: timezone,
    p_industry: industry,
    p_locale: locale,
  });
  if (error) return { error: error.message };

  (await cookies()).set(ORG_COOKIE, String(data), { path: "/", maxAge: YEAR, sameSite: "lax" });
  redirect("/dashboard");
}

/** Donne à l'utilisateur courant un accès Analyste (lecture seule complète) aux entreprises de démo. */
export async function joinDemo(): Promise<ActionState> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) redirect("/login");

  const admin = createAdminClient();
  if (!admin) return { error: "demo_unavailable" };

  const { data: orgs, error } = await admin.from("organizations").select("id").eq("is_demo", true);
  if (error) return { error: error.message };
  if (!orgs?.length) return { error: "demo_unavailable" };

  const { error: insertError } = await admin
    .from("memberships")
    .upsert(
      orgs.map((o) => ({ organization_id: o.id, user_id: user.id, role: "analyst" })),
      { onConflict: "organization_id,user_id", ignoreDuplicates: true },
    );
  if (insertError) return { error: insertError.message };
  redirect("/dashboard");
}

export async function updateOrganization(_: ActionState, formData: FormData): Promise<ActionState> {
  const ctx = await getAppContext();
  if (!ctx.isAdmin) return { error: "forbidden" };
  const brand = String(formData.get("brand_color") ?? "");
  const locale = String(formData.get("default_locale") ?? ctx.org.default_locale);
  const { error } = await ctx.supabase
    .from("organizations")
    .update({
      name: String(formData.get("name") ?? ctx.org.name).trim() || ctx.org.name,
      timezone: String(formData.get("timezone") ?? ctx.org.timezone),
      brand_color: /^#[0-9a-fA-F]{6}$/.test(brand) ? brand : null,
      default_locale: isLocale(locale) ? locale : ctx.org.default_locale,
    })
    .eq("id", ctx.org.id);
  if (error) return { error: error.message };
  revalidatePath("/dashboard", "layout");
  return { ok: true };
}
