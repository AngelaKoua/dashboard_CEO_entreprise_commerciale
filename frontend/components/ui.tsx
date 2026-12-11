import clsx from "clsx";
import { AlertTriangle, ArrowDownRight, ArrowUpRight, CheckCircle2, Info, Lock, Minus, OctagonAlert } from "lucide-react";
import type { ReactNode } from "react";

export function PageHeader({ title, subtitle, actions }: { title: string; subtitle?: ReactNode; actions?: ReactNode }) {
  return (
    <div className="flex flex-wrap items-end justify-between gap-3">
      <div>
        <h1 className="text-xl font-semibold tracking-tight text-ink">{title}</h1>
        {subtitle && <p className="mt-1 text-sm text-ink-3">{subtitle}</p>}
      </div>
      {actions}
    </div>
  );
}

export function Card({ title, subtitle, actions, children, className, bodyClassName }: {
  title?: string;
  subtitle?: ReactNode;
  actions?: ReactNode;
  children: ReactNode;
  className?: string;
  bodyClassName?: string;
}) {
  return (
    <section className={clsx("rounded-xl border border-line bg-surface", className)}>
      {(title || actions) && (
        <header className="flex items-start justify-between gap-3 px-5 pt-4">
          <div>
            {title && <h2 className="text-sm font-semibold text-ink">{title}</h2>}
            {subtitle && <p className="mt-0.5 text-xs text-ink-3">{subtitle}</p>}
          </div>
          {actions}
        </header>
      )}
      <div className={clsx("p-5", title && "pt-3", bodyClassName)}>{children}</div>
    </section>
  );
}

export type Tone = "good" | "bad" | "neutral";

export interface DeltaInfo {
  text: string;
  direction: "up" | "down" | "flat";
  tone: Tone;
}

export function Delta({ delta, caption }: { delta: DeltaInfo; caption?: string }) {
  const Icon = delta.direction === "up" ? ArrowUpRight : delta.direction === "down" ? ArrowDownRight : Minus;
  return (
    <span className="inline-flex items-center gap-1 text-xs">
      <span
        className={clsx(
          "inline-flex items-center gap-0.5 font-medium tabular",
          delta.tone === "good" && "text-good-text",
          delta.tone === "bad" && "text-critical-text",
          delta.tone === "neutral" && "text-ink-2",
        )}
      >
        <Icon className="size-3.5" aria-hidden />
        {delta.text}
      </span>
      {caption && <span className="text-ink-3">{caption}</span>}
    </span>
  );
}

export function KpiCard({ label, value, delta, caption, hint, progress }: {
  label: string;
  value: string;
  delta?: DeltaInfo | null;
  caption?: string;
  hint?: string;
  progress?: { ratio: number; label: string } | null;
}) {
  return (
    <div className="rounded-xl border border-line bg-surface p-4" title={hint}>
      <p className="text-xs font-medium text-ink-3">{label}</p>
      <p className="mt-1.5 text-2xl font-semibold tracking-tight text-ink tabular">{value}</p>
      <div className="mt-1.5 min-h-4">{delta && <Delta delta={delta} caption={caption} />}</div>
      {progress && (
        <div className="mt-3">
          <div className="h-1.5 overflow-hidden rounded-full bg-surface-2">
            <div
              className="h-full rounded-full"
              style={{
                width: `${Math.min(100, Math.max(2, progress.ratio * 100))}%`,
                background: progress.ratio >= 1 ? "var(--good)" : "var(--brand)",
              }}
            />
          </div>
          <p className="mt-1.5 text-xs text-ink-3">{progress.label}</p>
        </div>
      )}
    </div>
  );
}

export function KpiGrid({ children }: { children: ReactNode }) {
  return <div className="grid grid-cols-2 gap-3 md:grid-cols-3 xl:grid-cols-6">{children}</div>;
}

const BADGE_TONES = {
  neutral: "bg-surface-2 text-ink-2",
  good: "bg-[color-mix(in_oklab,var(--good)_14%,transparent)] text-good-text",
  warning: "bg-[color-mix(in_oklab,var(--warning)_18%,transparent)] text-warning-text",
  critical: "bg-[color-mix(in_oklab,var(--critical)_14%,transparent)] text-critical-text",
  brand: "bg-[color-mix(in_oklab,var(--brand)_14%,transparent)] text-ink",
} as const;

export function Badge({ tone = "neutral", children }: { tone?: keyof typeof BADGE_TONES; children: ReactNode }) {
  return (
    <span className={clsx("inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-xs font-medium whitespace-nowrap", BADGE_TONES[tone])}>
      {children}
    </span>
  );
}

/** Statut toujours porté par une icône + un libellé, jamais par la couleur seule. */
export function StatusBadge({ status, label }: { status: "good" | "warning" | "critical" | "info"; label: string }) {
  const Icon = status === "good" ? CheckCircle2 : status === "warning" ? AlertTriangle : status === "critical" ? OctagonAlert : Info;
  return (
    <Badge tone={status === "info" ? "neutral" : status}>
      <Icon className="size-3.5" aria-hidden />
      {label}
    </Badge>
  );
}

export function EmptyState({ children }: { children: ReactNode }) {
  return <p className="py-8 text-center text-sm text-ink-3">{children}</p>;
}

export function Forbidden({ title, text }: { title: string; text: string }) {
  return (
    <div className="mx-auto mt-16 max-w-md rounded-xl border border-line bg-surface p-8 text-center">
      <Lock className="mx-auto size-6 text-ink-3" aria-hidden />
      <h1 className="mt-3 text-lg font-semibold text-ink">{title}</h1>
      <p className="mt-2 text-sm text-ink-2">{text}</p>
    </div>
  );
}

// -----------------------------------------------------------------------------
// Tableau de données simple (rendu serveur)
// -----------------------------------------------------------------------------
export interface Column<T> {
  key: string;
  header: string;
  cell: (row: T) => ReactNode;
  align?: "left" | "right";
  className?: string;
}

export function DataTable<T>({ columns, rows, rowKey, footer, empty }: {
  columns: Column<T>[];
  rows: T[];
  rowKey: (row: T) => string;
  footer?: ReactNode;
  empty?: string;
}) {
  if (rows.length === 0 && empty) return <EmptyState>{empty}</EmptyState>;
  return (
    <div className="-mx-5 overflow-x-auto">
      <table className="w-full min-w-[560px] border-collapse text-sm">
        <thead>
          <tr className="border-b border-line">
            {columns.map((c) => (
              <th
                key={c.key}
                scope="col"
                className={clsx(
                  "px-5 py-2 text-xs font-medium whitespace-nowrap text-ink-3",
                  c.align === "right" ? "text-right" : "text-left",
                )}
              >
                {c.header}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={rowKey(row)} className="border-b border-line last:border-0 hover:bg-surface-2/60">
              {columns.map((c) => (
                <td
                  key={c.key}
                  className={clsx("px-5 py-2.5 text-ink-2", c.align === "right" ? "text-right tabular" : "text-left", c.className)}
                >
                  {c.cell(row)}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
        {footer && <tfoot className="border-t border-line-strong font-medium text-ink">{footer}</tfoot>}
      </table>
    </div>
  );
}

// -----------------------------------------------------------------------------
// Barres horizontales (funnel, ventilations) — rendu serveur, survol = title
// -----------------------------------------------------------------------------
export function BarList({ items, colorVar = "var(--series-1)" }: {
  items: { key: string; label: string; value: number; display: string; detail?: string }[];
  colorVar?: string;
}) {
  const max = Math.max(...items.map((i) => Math.abs(i.value)), 1);
  return (
    <ul className="space-y-2.5">
      {items.map((i) => (
        <li key={i.key} title={i.detail ? `${i.label} · ${i.display} · ${i.detail}` : `${i.label} · ${i.display}`}>
          <div className="flex items-baseline justify-between gap-3 text-sm">
            <span className="truncate text-ink-2">{i.label}</span>
            <span className="shrink-0 font-medium text-ink tabular">
              {i.display}
              {i.detail && <span className="ml-2 text-xs font-normal text-ink-3">{i.detail}</span>}
            </span>
          </div>
          <div className="mt-1 h-2 rounded-sm bg-surface-2">
            <div
              className="bar-fill h-full"
              style={{ width: `${Math.max(1, (Math.abs(i.value) / max) * 100)}%`, background: i.value < 0 ? "var(--critical)" : colorVar }}
            />
          </div>
        </li>
      ))}
    </ul>
  );
}

/** Cascade du chiffre d'affaires au résultat. */
export function Waterfall({ steps }: {
  steps: { key: string; label: string; value: number; display: string; kind: "total" | "cost" | "subtotal" }[];
}) {
  const max = Math.max(...steps.map((s) => Math.abs(s.value)), 1);
  return (
    <ul className="space-y-2">
      {steps.map((s) => {
        const width = (Math.abs(s.value) / max) * 100;
        const color =
          s.kind === "cost" ? "var(--series-2)" : s.value < 0 ? "var(--critical)" : s.kind === "total" ? "var(--series-1)" : "var(--series-3)";
        return (
          <li key={s.key} className="grid grid-cols-[minmax(120px,180px)_1fr_auto] items-center gap-3" title={`${s.label} · ${s.display}`}>
            <span className={clsx("truncate text-sm", s.kind === "cost" ? "text-ink-2" : "font-medium text-ink")}>{s.label}</span>
            <div className="h-5 rounded-sm bg-surface-2">
              <div className="bar-fill h-full" style={{ width: `${Math.max(0.5, width)}%`, background: color }} />
            </div>
            <span className={clsx("text-right text-sm tabular", s.kind === "cost" ? "text-ink-2" : "font-semibold text-ink")}>{s.display}</span>
          </li>
        );
      })}
    </ul>
  );
}

/** Pastille de couleur d'une série (l'identité n'est jamais portée par la couleur seule). */
export function SeriesDot({ color }: { color: string }) {
  return <span aria-hidden className="inline-block size-2.5 shrink-0 rounded-full" style={{ background: color }} />;
}
