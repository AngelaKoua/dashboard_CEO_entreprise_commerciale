import type { Metadata } from "next";
import { Badge, Card, DataTable, PageHeader } from "@/components/ui";
import { getAppContext, type OrgRole } from "@/lib/context";
import { loadDimensions } from "@/lib/data";
import { OrganizationForm } from "./organization-form";

export const metadata: Metadata = { title: "Settings" };

export default async function SettingsPage() {
  const ctx = await getAppContext();
  const t = ctx.dict;
  const fmt = ctx.fmt;
  const dims = await loadDimensions(ctx);

  const { data: members } = await ctx.supabase
    .from("memberships")
    .select("user_id, role, created_at, profile:profiles(email, full_name)")
    .eq("organization_id", ctx.org.id)
    .order("created_at");
  const memberRows = (members ?? []) as unknown as {
    user_id: string;
    role: OrgRole;
    created_at: string;
    profile: { email: string | null; full_name: string | null } | null;
  }[];

  return (
    <>
      <PageHeader title={t.settings.title} subtitle={ctx.org.name} />

      <div className="grid gap-4 xl:grid-cols-2">
        <Card title={t.settings.organization} subtitle={ctx.isAdmin ? undefined : t.settings.adminOnly}>
          <OrganizationForm
            disabled={!ctx.isAdmin}
            org={{
              name: ctx.org.name,
              timezone: ctx.org.timezone,
              brand_color: ctx.org.brand_color ?? "#2a78d6",
              default_locale: ctx.org.default_locale,
              base_currency: ctx.org.base_currency,
            }}
            t={{ ...t.settings, save: t.common.save, saved: t.common.saved }}
          />
        </Card>

        <Card title={`${t.settings.members} (${memberRows.length})`}>
          <DataTable
            rows={memberRows}
            rowKey={(r) => r.user_id}
            columns={[
              {
                key: "who",
                header: "",
                cell: (r) => (
                  <div>
                    <p className="font-medium text-ink">
                      {r.profile?.full_name ?? r.profile?.email ?? r.user_id.slice(0, 8)}
                      {r.user_id === ctx.user.id && <span className="ml-1.5 text-xs font-normal text-ink-3">({t.settings.you})</span>}
                    </p>
                    <p className="text-xs text-ink-3">{r.profile?.email}</p>
                  </div>
                ),
              },
              { key: "role", header: t.settings.role, cell: (r) => <Badge tone={r.role === "owner" ? "brand" : "neutral"}>{t.roles[r.role]}</Badge> },
              { key: "since", header: "", align: "right", cell: (r) => fmt.date(r.created_at) },
            ]}
          />
        </Card>
      </div>

      <Card title={`${t.settings.markets} (${dims.markets.length})`}>
        <DataTable
          rows={dims.markets}
          rowKey={(r) => r.id}
          empty={t.common.noData}
          columns={[
            { key: "code", header: t.settings.code, cell: (r) => <span className="font-mono text-xs text-ink">{r.code}</span> },
            { key: "name", header: t.settings.name, cell: (r) => <span className="font-medium text-ink">{r.name}</span> },
            { key: "country", header: "ISO", cell: (r) => r.country_code ?? "—" },
            { key: "currency", header: t.settings.currency, cell: (r) => r.currency_code },
            {
              key: "delivery",
              header: t.settings.deliveryCost,
              align: "right",
              cell: (r) =>
                r.default_delivery_cost == null
                  ? "—"
                  : new Intl.NumberFormat(ctx.locale === "fr" ? "fr-FR" : "en-US", { style: "currency", currency: r.currency_code }).format(r.default_delivery_cost),
            },
          ]}
        />
      </Card>
    </>
  );
}
