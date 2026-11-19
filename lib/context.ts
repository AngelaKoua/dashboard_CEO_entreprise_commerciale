import "server-only";
import { cookies, headers } from "next/headers";
import { redirect } from "next/navigation";
import { cache } from "react";
import { todayInTimeZone } from "./dates";
import { createFormatter } from "./format";
import { getDictionary, isLocale, LOCALE_COOKIE, type Locale } from "./i18n";
import { createClient } from "./supabase/server";

export const ORG_COOKIE = "org";

export type OrgRole = "owner" | "admin" | "manager" | "analyst" | "member";

export interface Organization {
  id: string;
  name: string;
  slug: string;
  industry: string;
  base_currency: string;
  timezone: string;
  default_locale: Locale;
  brand_color: string | null;
  settings: Record<string, unknown>;
  is_demo: boolean;
}

export interface Membership {
  role: OrgRole;
  organization: Organization;
}

/** Langue : cookie explicite, sinon en-tête du navigateur, sinon français. */
export const getLocale = cache(async (fallback?: Locale): Promise<Locale> => {
  const cookieLocale = (await cookies()).get(LOCALE_COOKIE)?.value;
  if (isLocale(cookieLocale)) return cookieLocale;
  if (fallback) return fallback;
  const accept = (await headers()).get("accept-language") ?? "";
  return accept.toLowerCase().startsWith("en") ? "en" : "fr";
});

/**
 * Contexte de chaque page du dashboard : utilisateur, entreprises accessibles,
 * entreprise active, rôle et droits, langue et formateurs. Mis en cache par requête.
 */
export const getAppContext = cache(async () => {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) redirect("/login");

  const { data, error } = await supabase
    .from("memberships")
    .select(
      "role, organization:organizations(id, name, slug, industry, base_currency, timezone, default_locale, brand_color, settings, is_demo)",
    )
    .eq("user_id", user.id);
  if (error) throw new Error(error.message);

  const memberships = ((data ?? []) as unknown as Membership[])
    .filter((m) => m.organization)
    .sort((a, b) => Number(a.organization.is_demo) - Number(b.organization.is_demo) || a.organization.name.localeCompare(b.organization.name));
  if (memberships.length === 0) redirect("/onboarding");

  const selected = (await cookies()).get(ORG_COOKIE)?.value;
  const active = memberships.find((m) => m.organization.id === selected) ?? memberships[0];
  const org = active.organization;
  const role = active.role;

  const locale = await getLocale(org.default_locale);
  const dict = getDictionary(locale);
  const today = todayInTimeZone(org.timezone);

  return {
    supabase,
    user,
    memberships,
    org,
    role,
    canWrite: role === "owner" || role === "admin" || role === "manager",
    isAdmin: role === "owner" || role === "admin",
    /** Coûts, marges, trésorerie, charges */
    canSeeFinancials: role === "owner" || role === "admin" || role === "analyst",
    locale,
    dict,
    fmt: createFormatter(locale, org.base_currency, org.timezone),
    today,
  };
});

export type AppContext = Awaited<ReturnType<typeof getAppContext>>;
