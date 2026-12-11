import { ArrowRight } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";
import { Card, PageHeader } from "@/components/ui";
import { getPageContext } from "@/lib/context";

export const metadata: Metadata = { title: "Guide" };

/** Page du dashboard associée à une section du guide, le cas échéant. */
const SECTION_LINKS: Record<string, string> = {
  modules: "/dashboard",
  integrations: "/dashboard/integrations",
  copilot: "/dashboard/copilot",
  settings: "/dashboard/settings",
};

export default async function GuidePage() {
  const ctx = await getPageContext();
  const t = ctx.dict.guide;

  return (
    <>
      <PageHeader title={t.title} subtitle={t.subtitle} />

      <div className="grid gap-6 xl:grid-cols-[14rem_1fr] xl:items-start">
        <nav aria-label={t.toc} className="rounded-xl border border-line bg-surface p-4 xl:sticky xl:top-20">
          <p className="pb-2 text-[11px] font-medium tracking-wide text-ink-3 uppercase">{t.toc}</p>
          <ol className="space-y-0.5 text-sm">
            {t.sections.map((s, i) => (
              <li key={s.id}>
                <a href={`#${s.id}`} className="flex gap-2 rounded-md px-2 py-1 text-ink-2 hover:bg-surface-2 hover:text-ink">
                  <span className="w-4 shrink-0 text-ink-3 tabular">{i + 1}</span>
                  {s.title}
                </a>
              </li>
            ))}
          </ol>
        </nav>

        <div className="min-w-0 space-y-4">
          {t.sections.map((s, i) => {
            const href = SECTION_LINKS[s.id];
            return (
              <div key={s.id} id={s.id} className="scroll-mt-20">
                <Card
                  title={`${i + 1}. ${s.title}`}
                  subtitle={s.text}
                  actions={
                    href ? (
                      <Link href={href} className="inline-flex shrink-0 items-center gap-1 text-xs font-medium text-brand hover:underline">
                        {t.open}
                        <ArrowRight className="size-3.5" aria-hidden />
                      </Link>
                    ) : undefined
                  }
                >
                  <dl className="grid gap-x-8 gap-y-4 md:grid-cols-2">
                    {s.items.map((item) => (
                      <div key={item.label}>
                        <dt className="text-sm font-medium text-ink">{item.label}</dt>
                        <dd className="mt-1 text-sm leading-relaxed text-ink-2">{item.text}</dd>
                      </div>
                    ))}
                  </dl>
                </Card>
              </div>
            );
          })}
          <p className="text-right">
            <a href="#"className="text-xs font-medium text-ink-3 hover:text-ink">
              ↑ {t.backToTop}
            </a>
          </p>
        </div>
      </div>
    </>
  );
}
