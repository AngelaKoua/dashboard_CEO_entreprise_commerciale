import type { Metadata } from "next";
import { getLocale } from "@/lib/context";
import { getDictionary } from "@/lib/i18n";
import { isDemoLoginEnabled } from "@ceo/backend/server/features";
import { isSupabaseConfigured } from "@ceo/backend/server/supabase";
import { LoginForm, type AuthNotice } from "./login-form";

export const metadata: Metadata = { title: "Login" };

const NOTICES: AuthNotice[] = ["confirmed", "link_expired", "link_invalid"];

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ [key: string]: string | string[] | undefined }> }) {
  const { auth } = await searchParams;
  const notice = NOTICES.find((n) => n === auth);
  const locale = await getLocale();
  const t = getDictionary(locale);
  const demoEnabled = isDemoLoginEnabled();

  return (
    <main className="grid min-h-screen lg:grid-cols-2">
      <div className="flex items-center justify-center p-6">
        <div className="w-full max-w-sm">
          <div className="mb-8 flex items-center gap-2">
            <span className="grid size-8 place-items-center rounded-lg bg-brand text-sm font-bold text-white">C</span>
            <span className="font-semibold text-ink">{t.common.appName}</span>
          </div>
          {isSupabaseConfigured() ? (
            <LoginForm t={t.auth} demoEnabled={demoEnabled} locale={locale} notice={notice} />
          ) : (
            <p className="rounded-lg border border-line bg-surface p-4 text-sm text-ink-2">{t.auth.notConfigured}</p>
          )}
        </div>
      </div>
      <aside className="hidden flex-col justify-center gap-6 border-l border-line bg-surface p-12 lg:flex">
        <p className="max-w-md text-2xl font-semibold tracking-tight text-ink">{t.auth.subtitle}</p>
        <ul className="grid max-w-md grid-cols-2 gap-3 text-sm text-ink-2">
          {[t.nav.sales, t.nav.profitability, t.nav.marketing, t.nav.logistics, t.nav.inventory, t.nav.cash].map((label, i) => (
            <li key={label} className="flex items-center gap-2 rounded-lg border border-line px-3 py-2">
              <span className="size-2 rounded-full" style={{ background: `var(--series-${i + 1})` }} aria-hidden />
              {label}
            </li>
          ))}
        </ul>
      </aside>
    </main>
  );
}
