import { LogOut } from "lucide-react";
import { Suspense, type CSSProperties } from "react";
import { LocaleSwitch, OrgSwitcher, PeriodFilter, SidebarNav, ThemeToggle, type NavSection } from "@/components/shell";
import { Badge } from "@/components/ui";
import { signOut } from "@ceo/backend/actions/account";
import { getPageContext } from "@/lib/context";
import { loadDimensions } from "@ceo/backend/server/data";
import { PERIOD_KEYS } from "@ceo/backend/core/dates";

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const ctx = await getPageContext();
  const { markets } = await loadDimensions(ctx);
  const t = ctx.dict;

  const sections: NavSection[] = [
    {
      title: t.nav.analyze,
      items: [
        { key: "overview", href: "/dashboard", label: t.nav.overview },
        { key: "sales", href: "/dashboard/sales", label: t.nav.sales },
        { key: "profitability", href: "/dashboard/profitability", label: t.nav.profitability, locked: !ctx.canSeeFinancials },
        { key: "marketing", href: "/dashboard/marketing", label: t.nav.marketing },
        { key: "copilot", href: "/dashboard/copilot", label: t.nav.copilot },
      ],
    },
    {
      title: t.nav.operate,
      items: [
        { key: "logistics", href: "/dashboard/logistics", label: t.nav.logistics },
        { key: "inventory", href: "/dashboard/inventory", label: t.nav.inventory },
        { key: "cash", href: "/dashboard/cash", label: t.nav.cash, locked: !ctx.canSeeFinancials },
        { key: "alerts", href: "/dashboard/alerts", label: t.nav.alerts },
      ],
    },
    {
      title: t.nav.admin,
      items: [
        { key: "integrations", href: "/dashboard/integrations", label: t.nav.integrations, locked: !ctx.canSeeFinancials },
        { key: "settings", href: "/dashboard/settings", label: t.nav.settings },
        { key: "guide", href: "/dashboard/guide", label: t.nav.guide },
      ],
    },
  ];

  const brandStyle = ctx.org.brand_color ? ({ "--brand": ctx.org.brand_color } as CSSProperties) : undefined;

  return (
    <div className="min-h-screen lg:pl-60" style={brandStyle}>
      <aside className="z-20 flex flex-col border-b border-line bg-surface lg:fixed lg:inset-y-0 lg:left-0 lg:w-60 lg:border-r lg:border-b-0">
        <div className="flex items-center gap-2 px-4 pt-4 pb-3">
          <span className="grid size-7 place-items-center rounded-lg bg-brand text-xs font-bold text-white">
            {ctx.org.name.slice(0, 1).toUpperCase()}
          </span>
          <span className="text-sm font-semibold text-ink">{t.common.appName}</span>
        </div>
        <div className="px-3">
          <OrgSwitcher
            current={ctx.org.id}
            label={t.nav.switchOrg}
            orgs={ctx.memberships.map((m) => ({ id: m.organization.id, name: m.organization.name, isDemo: m.organization.is_demo, role: m.role }))}
          />
        </div>
        <div className="hidden flex-1 lg:flex lg:flex-col">
          <Suspense>
            <SidebarNav sections={sections} />
          </Suspense>
        </div>
        <div className="hidden border-t border-line px-4 py-3 lg:block">
          <p className="truncate text-xs text-ink-2">{ctx.user.email}</p>
          <div className="mt-1 flex items-center gap-1.5">
            <Badge>{t.roles[ctx.role]}</Badge>
            {ctx.org.is_demo && <Badge tone="brand">{t.common.demo}</Badge>}
          </div>
        </div>
        {/* Navigation mobile : liste horizontale défilante */}
        <div className="overflow-x-auto lg:hidden">
          <Suspense>
            <MobileNav sections={sections} />
          </Suspense>
        </div>
      </aside>

      <div className="flex min-h-screen flex-col">
        <header className="sticky top-0 z-10 flex flex-wrap items-center justify-between gap-3 border-b border-line bg-bg/90 px-4 py-3 backdrop-blur lg:px-8">
          <Suspense>
            <PeriodFilter
              periods={PERIOD_KEYS.map((k) => ({ key: k, label: t.period[k] }))}
              markets={markets.map((m) => ({ id: m.id, name: m.name }))}
              labels={{ period: t.period.label, market: t.filters.market, allMarkets: t.filters.allMarkets }}
            />
          </Suspense>
          <div className="flex items-center gap-2">
            <LocaleSwitch current={ctx.locale} label={t.common.language} />
            <ThemeToggle labels={{ light: t.common.light, dark: t.common.dark }} />
            <form action={signOut}>
              <button className="rounded-md p-1.5 text-ink-3 hover:bg-surface-2 hover:text-ink" title={t.common.logout} aria-label={t.common.logout}>
                <LogOut className="size-4" />
              </button>
            </form>
          </div>
        </header>
        <main className="flex-1 space-y-6 px-4 py-6 lg:px-8">{children}</main>
      </div>
    </div>
  );
}

function MobileNav({ sections }: { sections: NavSection[] }) {
  return (
    <div className="[&_nav]:flex [&_nav]:space-y-0 [&_nav]:gap-4 [&_nav]:py-2 [&_nav>div]:shrink-0 [&_ul]:flex [&_ul]:gap-1 [&_p]:hidden">
      <SidebarNav sections={sections} />
    </div>
  );
}
