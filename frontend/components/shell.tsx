"use client";

import clsx from "clsx";
import {
  Bell,
  BookOpen,
  Bot,
  Building2,
  ChartPie,
  Globe,
  LayoutDashboard,
  Megaphone,
  Moon,
  Package,
  Plug,
  Settings,
  ShoppingCart,
  Sun,
  Truck,
  Wallet,
} from "lucide-react";
import Link from "next/link";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useRef, useTransition } from "react";
import { setLocale, switchOrganization } from "@ceo/backend/actions/account";

const ICONS = {
  overview: LayoutDashboard,
  sales: ShoppingCart,
  profitability: ChartPie,
  marketing: Megaphone,
  logistics: Truck,
  inventory: Package,
  cash: Wallet,
  alerts: Bell,
  copilot: Bot,
  integrations: Plug,
  settings: Settings,
  guide: BookOpen,
} as const;

export type NavKey = keyof typeof ICONS;

export interface NavSection {
  title: string;
  items: { key: NavKey; href: string; label: string; locked?: boolean; badge?: number }[];
}

/** Conserve les filtres (période, marché) en changeant de page. */
function useFilterQuery() {
  const sp = useSearchParams();
  const keep = new URLSearchParams();
  for (const k of ["period", "market"]) {
    const v = sp.get(k);
    if (v) keep.set(k, v);
  }
  const q = keep.toString();
  return q ? `?${q}` : "";
}

export function SidebarNav({ sections }: { sections: NavSection[] }) {
  const pathname = usePathname();
  const query = useFilterQuery();
  return (
    <nav className="flex-1 space-y-5 overflow-y-auto px-3 py-4">
      {sections.map((section) => (
        <div key={section.title}>
          <p className="px-2 pb-1.5 text-[11px] font-medium tracking-wide text-ink-3 uppercase">{section.title}</p>
          <ul className="space-y-0.5">
            {section.items.map((item) => {
              const Icon = ICONS[item.key];
              const active = item.href === "/dashboard" ? pathname === "/dashboard" : pathname.startsWith(item.href);
              return (
                <li key={item.key}>
                  <Link
                    href={`${item.href}${query}`}
                    aria-current={active ? "page" : undefined}
                    className={clsx(
                      "flex items-center gap-2.5 rounded-md px-2 py-1.5 text-sm transition-colors",
                      active ? "bg-surface-2 font-medium text-ink" : "text-ink-2 hover:bg-surface-2/70 hover:text-ink",
                      item.locked && "opacity-60",
                    )}
                  >
                    <Icon className={clsx("size-4 shrink-0", active ? "text-brand" : "text-ink-3")} aria-hidden />
                    <span className="truncate">{item.label}</span>
                    {item.badge ? (
                      <span className="ml-auto rounded-full bg-critical px-1.5 text-[11px] font-semibold text-white tabular">
                        {item.badge}
                      </span>
                    ) : null}
                  </Link>
                </li>
              );
            })}
          </ul>
        </div>
      ))}
    </nav>
  );
}

export function OrgSwitcher({ current, orgs, label }: {
  current: string;
  orgs: { id: string; name: string; isDemo: boolean; role: string }[];
  label: string;
}) {
  const formRef = useRef<HTMLFormElement>(null);
  if (orgs.length < 2) {
    const o = orgs[0];
    return (
      <div className="flex items-center gap-2 rounded-md px-2 py-1.5 text-sm font-medium text-ink">
        <Building2 className="size-4 text-ink-3" aria-hidden />
        <span className="truncate">{o?.name}</span>
      </div>
    );
  }
  return (
    <form ref={formRef} action={switchOrganization}>
      <label className="sr-only" htmlFor="org-switch">
        {label}
      </label>
      <div className="relative">
        <Building2 className="pointer-events-none absolute top-1/2 left-2 size-4 -translate-y-1/2 text-ink-3" aria-hidden />
        <select
          id="org-switch"
          name="orgId"
          defaultValue={current}
          onChange={() => formRef.current?.requestSubmit()}
          className="w-full appearance-none truncate rounded-md border border-line bg-surface py-1.5 pr-7 pl-8 text-sm font-medium text-ink outline-none focus:border-brand"
        >
          {orgs.map((o) => (
            <option key={o.id} value={o.id}>
              {o.name}
              {o.isDemo ? " · demo" : ""}
            </option>
          ))}
        </select>
        <span className="pointer-events-none absolute top-1/2 right-2 -translate-y-1/2 text-xs text-ink-3">▾</span>
      </div>
    </form>
  );
}

export function PeriodFilter({ periods, markets, labels }: {
  periods: { key: string; label: string }[];
  markets: { id: string; name: string }[];
  labels: { period: string; market: string; allMarkets: string };
}) {
  const router = useRouter();
  const pathname = usePathname();
  const sp = useSearchParams();
  const [pending, startTransition] = useTransition();
  const current = periods.some((p) => p.key === sp.get("period")) ? sp.get("period") : "30d";
  const currentMarket = sp.get("market");

  const update = (key: string, value: string | null) => {
    const next = new URLSearchParams(sp.toString());
    if (value) next.set(key, value);
    else next.delete(key);
    next.delete("page");
    startTransition(() => router.push(`${pathname}?${next.toString()}`, { scroll: false }));
  };

  return (
    <div className={clsx("flex flex-wrap items-center gap-2", pending && "opacity-70")} aria-busy={pending}>
      <div role="group" aria-label={labels.period} className="flex rounded-lg border border-line bg-surface p-0.5">
        {periods.map((p) => (
          <button
            key={p.key}
            type="button"
            onClick={() => update("period", p.key)}
            aria-pressed={p.key === current}
            className={clsx(
              "rounded-md px-2.5 py-1 text-xs font-medium whitespace-nowrap transition-colors",
              p.key === current ? "bg-surface-2 text-ink" : "text-ink-3 hover:text-ink",
            )}
          >
            {p.label}
          </button>
        ))}
      </div>
      {markets.length > 1 && (
        <select
          aria-label={labels.market}
          value={currentMarket ?? ""}
          onChange={(e) => update("market", e.target.value || null)}
          className="rounded-lg border border-line bg-surface px-2.5 py-1.5 text-xs font-medium text-ink outline-none focus:border-brand"
        >
          <option value="">{labels.allMarkets}</option>
          {markets.map((m) => (
            <option key={m.id} value={m.id}>
              {m.name}
            </option>
          ))}
        </select>
      )}
    </div>
  );
}

export function LocaleSwitch({ current, label }: { current: "fr" | "en"; label: string }) {
  return (
    <form action={setLocale} className="flex items-center">
      <Globe className="mr-1 size-4 text-ink-3" aria-hidden />
      <span className="sr-only">{label}</span>
      {(["fr", "en"] as const).map((l) => (
        <button
          key={l}
          name="locale"
          value={l}
          aria-pressed={l === current}
          className={clsx(
            "rounded px-1.5 py-0.5 text-xs font-semibold uppercase",
            l === current ? "bg-surface-2 text-ink" : "text-ink-3 hover:text-ink",
          )}
        >
          {l}
        </button>
      ))}
    </form>
  );
}

export function ThemeToggle({ labels }: { labels: { light: string; dark: string } }) {
  // Pas d'état React : l'icône suit la classe .dark via CSS, sans risque de décalage à l'hydratation.
  const toggle = () => {
    const next = !document.documentElement.classList.contains("dark");
    document.documentElement.classList.toggle("dark", next);
    try {
      localStorage.setItem("theme", next ? "dark" : "light");
    } catch {
      // stockage indisponible : le choix vaut pour la session
    }
  };
  return (
    <button
      type="button"
      onClick={toggle}
      className="rounded-md p-1.5 text-ink-3 hover:bg-surface-2 hover:text-ink"
      aria-label={`${labels.light} / ${labels.dark}`}
      title={`${labels.light} / ${labels.dark}`}
    >
      <Sun className="hidden size-4 dark:block" aria-hidden />
      <Moon className="size-4 dark:hidden" aria-hidden />
    </button>
  );
}
