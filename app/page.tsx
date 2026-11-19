import { ArrowRight, Bot, ChartPie, Package, Plug, ShoppingCart, Wallet } from "lucide-react";
import Link from "next/link";
import { LocaleSwitch, ThemeToggle } from "@/components/shell";
import { getLocale } from "@/lib/context";
import { getDictionary } from "@/lib/i18n";
import { createClient, isSupabaseConfigured } from "@/lib/supabase/server";

const FEATURE_ICONS = [ShoppingCart, ChartPie, Wallet, Package, Plug, Bot];

// Aperçu illustratif (valeurs statiques, pas des données réelles)
const PREVIEW_BARS = [38, 44, 41, 52, 47, 58, 55, 61, 57, 66, 63, 70, 68, 74];

export default async function Landing() {
  const locale = await getLocale();
  const t = getDictionary(locale);
  const l = t.landing;
  let signedIn = false;
  if (isSupabaseConfigured()) {
    const supabase = await createClient();
    signedIn = Boolean((await supabase.auth.getUser()).data.user);
  }
  const demoEnabled = Boolean(process.env.DEMO_EMAIL && process.env.DEMO_PASSWORD);

  return (
    <div className="min-h-screen">
      <header className="mx-auto flex max-w-6xl items-center justify-between px-4 py-5">
        <div className="flex items-center gap-2">
          <span className="grid size-8 place-items-center rounded-lg bg-brand text-sm font-bold text-white">C</span>
          <span className="font-semibold text-ink">{t.common.appName}</span>
        </div>
        <div className="flex items-center gap-2">
          <LocaleSwitch current={locale} label={t.common.language} />
          <ThemeToggle labels={{ light: t.common.light, dark: t.common.dark }} />
          <Link href={signedIn ? "/dashboard" : "/login"} className="ml-2 rounded-lg border border-line px-3 py-1.5 text-sm font-medium text-ink hover:bg-surface">
            {signedIn ? l.ctaDashboard : l.ctaLogin}
          </Link>
        </div>
      </header>

      <main className="mx-auto max-w-6xl px-4">
        <section className="grid items-center gap-10 py-12 lg:grid-cols-2 lg:py-20">
          <div>
            <p className="text-xs font-semibold tracking-wide text-brand uppercase">{l.tagline}</p>
            <h1 className="mt-3 text-4xl font-semibold tracking-tight text-ink sm:text-5xl">{l.title}</h1>
            <p className="mt-5 max-w-xl text-lg text-ink-2">{l.subtitle}</p>
            <div className="mt-8 flex flex-wrap gap-3">
              <Link
                href={signedIn ? "/dashboard" : "/login"}
                className="inline-flex items-center gap-2 rounded-lg bg-brand px-5 py-2.5 text-sm font-semibold text-white hover:opacity-90"
              >
                {signedIn ? l.ctaDashboard : demoEnabled ? l.ctaDemo : l.ctaLogin}
                <ArrowRight className="size-4" aria-hidden />
              </Link>
            </div>
          </div>

          {/* Aperçu stylisé du dashboard */}
          <div aria-hidden className="rounded-2xl border border-line bg-surface p-5 shadow-sm">
            <div className="grid grid-cols-3 gap-3">
              {[
                { label: t.kpi.revenue, value: "184 k€", delta: "+12,4 %" },
                { label: t.kpi.deliveryRate, value: "68,2 %", delta: "+1,8 pts" },
                { label: t.kpi.contribution, value: "41 k€", delta: "+9,1 %" },
              ].map((k) => (
                <div key={k.label} className="rounded-lg border border-line p-3">
                  <p className="truncate text-[11px] text-ink-3">{k.label}</p>
                  <p className="mt-1 text-lg font-semibold text-ink tabular">{k.value}</p>
                  <p className="text-[11px] font-medium text-good-text">{k.delta}</p>
                </div>
              ))}
            </div>
            <div className="mt-4 flex h-36 items-end gap-1.5 rounded-lg border border-line p-3">
              {PREVIEW_BARS.map((h, i) => (
                <div key={i} className="flex-1 rounded-t" style={{ height: `${h}%`, background: "var(--series-1)", opacity: 0.55 + (i / PREVIEW_BARS.length) * 0.45 }} />
              ))}
            </div>
            <div className="mt-4 space-y-2">
              {[78, 64, 51, 36].map((w, i) => (
                <div key={i} className="h-2 rounded-sm bg-surface-2">
                  <div className="bar-fill h-full" style={{ width: `${w}%`, background: `var(--series-${i + 1})` }} />
                </div>
              ))}
            </div>
          </div>
        </section>

        <section className="py-10">
          <h2 className="text-2xl font-semibold tracking-tight text-ink">{l.featuresTitle}</h2>
          <div className="mt-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {l.features.map((f, i) => {
              const Icon = FEATURE_ICONS[i] ?? Bot;
              return (
                <div key={f.title} className="rounded-xl border border-line bg-surface p-5">
                  <Icon className="size-5 text-brand" aria-hidden />
                  <h3 className="mt-3 font-semibold text-ink">{f.title}</h3>
                  <p className="mt-1.5 text-sm text-ink-2">{f.text}</p>
                </div>
              );
            })}
          </div>
        </section>

        <section className="grid gap-4 py-10 lg:grid-cols-2">
          <div className="rounded-xl border border-line bg-surface p-6">
            <h2 className="text-lg font-semibold text-ink">{l.demoTitle}</h2>
            <ul className="mt-4 space-y-3">
              {l.demos.map((d, i) => (
                <li key={d.name} className="flex gap-3">
                  <span className="mt-1.5 size-2.5 shrink-0 rounded-full" style={{ background: `var(--series-${i + 1})` }} aria-hidden />
                  <div>
                    <p className="font-medium text-ink">{d.name}</p>
                    <p className="text-sm text-ink-2">{d.text}</p>
                  </div>
                </li>
              ))}
            </ul>
          </div>
          <div className="rounded-xl border border-line bg-surface p-6">
            <h2 className="text-lg font-semibold text-ink">{l.archTitle}</h2>
            <ul className="mt-4 space-y-2.5 text-sm text-ink-2">
              {l.arch.map((a) => (
                <li key={a} className="flex gap-2">
                  <span className="text-brand" aria-hidden>
                    →
                  </span>
                  {a}
                </li>
              ))}
            </ul>
            <p className="mt-5 flex flex-wrap gap-1.5">
              {["Next.js 16", "React 19", "TypeScript", "Supabase", "PostgreSQL", "Tailwind CSS 4", "Recharts", "Vitest", "Groq"].map((s) => (
                <span key={s} className="rounded-full bg-surface-2 px-2.5 py-0.5 text-xs font-medium text-ink-2">
                  {s}
                </span>
              ))}
            </p>
          </div>
        </section>
      </main>

      <footer className="mx-auto max-w-6xl px-4 py-10 text-xs text-ink-3">© {new Date().getFullYear()} {t.common.appName}</footer>
    </div>
  );
}
