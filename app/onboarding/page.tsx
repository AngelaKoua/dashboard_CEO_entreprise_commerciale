import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getLocale } from "@/lib/context";
import { getDictionary } from "@/lib/i18n";
import { createClient } from "@/lib/supabase/server";
import { CreateOrgForm, JoinDemoButton } from "./forms";

export const metadata: Metadata = { title: "Onboarding" };

export default async function OnboardingPage() {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) redirect("/login");

  const { count } = await supabase.from("memberships").select("organization_id", { count: "exact", head: true }).eq("user_id", user.id);
  const locale = await getLocale();
  const t = getDictionary(locale);
  const demoAvailable = Boolean(process.env.SUPABASE_SERVICE_ROLE_KEY);

  return (
    <main className="mx-auto max-w-4xl px-4 py-12">
      <h1 className="text-2xl font-semibold tracking-tight text-ink">{t.onboarding.title}</h1>
      <p className="mt-1 text-sm text-ink-3">{t.onboarding.subtitle}</p>
      {count ? (
        <p className="mt-2 text-sm">
          <Link href="/dashboard" className="font-medium text-brand hover:underline">
            ← {t.nav.overview}
          </Link>
        </p>
      ) : null}

      <div className="mt-8 grid gap-4 md:grid-cols-2">
        <section className="rounded-xl border border-line bg-surface p-6">
          <h2 className="font-semibold text-ink">{t.onboarding.createTitle}</h2>
          <CreateOrgForm t={t.onboarding} createLabel={t.common.create} locale={locale} />
        </section>
        <section className="flex flex-col rounded-xl border border-line bg-surface p-6">
          <h2 className="font-semibold text-ink">{t.onboarding.demoTitle}</h2>
          <p className="mt-2 flex-1 text-sm text-ink-2">{t.onboarding.demoText}</p>
          {demoAvailable ? (
            <JoinDemoButton label={t.onboarding.demoButton} unavailable={t.onboarding.demoUnavailable} />
          ) : (
            <p className="mt-4 rounded-md bg-surface-2 px-3 py-2 text-xs text-ink-3">{t.onboarding.demoUnavailable}</p>
          )}
        </section>
      </div>
    </main>
  );
}
