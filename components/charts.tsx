"use client";

import { useMemo } from "react";
import {
  Area,
  AreaChart,
  Bar,
  BarChart,
  CartesianGrid,
  Line,
  LineChart,
  ReferenceLine,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
  type TooltipContentProps,
} from "recharts";
import type { NameType, ValueType } from "recharts/types/component/DefaultTooltipContent";
import { createFormatter, type FormatKind } from "@/lib/format";
import type { Locale } from "@/lib/i18n";

export interface SeriesDef {
  key: string;
  label: string;
  /** Variable CSS de la palette catégorielle, ex. "var(--series-1)" */
  color: string;
}

export interface TrendChartProps {
  data: Record<string, string | number | null>[];
  series: SeriesDef[];
  kind?: "line" | "area" | "bar";
  valueFormat: FormatKind;
  locale: Locale;
  currency: string;
  /** Granularité de l'axe X */
  bucket?: "day" | "week" | "month";
  height?: number;
  reference?: { value: number; label: string } | null;
}

const AXIS = { fontSize: 11, fill: "var(--text-3)" };

export function TrendChart({
  data,
  series,
  kind = "line",
  valueFormat,
  locale,
  currency,
  bucket = "day",
  height = 240,
  reference,
}: TrendChartProps) {
  const fmt = useMemo(() => createFormatter(locale, currency), [locale, currency]);
  const xFormat = (v: string) =>
    bucket === "month"
      ? new Intl.DateTimeFormat(locale === "fr" ? "fr-FR" : "en-US", { month: "short", year: "2-digit", timeZone: "UTC" }).format(
          new Date(`${v}T12:00:00Z`),
        )
      : fmt.shortDate(v);
  const yFormat = (v: number) =>
    valueFormat === "money" || valueFormat === "moneyCompact"
      ? fmt.moneyCompact(v)
      : valueFormat === "pct"
        ? fmt.pct(v, 0)
        : fmt.compact(v);

  const renderTooltip = ({ active, payload, label }: TooltipContentProps<ValueType, NameType>) => {
    if (!active || !payload?.length) return null;
    return (
      <div className="rounded-lg border border-line bg-surface px-3 py-2 text-xs shadow-lg">
        <p className="mb-1 font-medium text-ink">{xFormat(String(label))}</p>
        {payload.map((p) => (
          <p key={String(p.dataKey)} className="flex items-center gap-2 text-ink-2">
            <span className="inline-block size-2 rounded-full" style={{ background: p.color }} aria-hidden />
            <span>{p.name}</span>
            <span className="ml-auto pl-3 font-medium text-ink tabular">{fmt.format(valueFormat, typeof p.value === "number" ? p.value : Number(p.value))}</span>
          </p>
        ))}
      </div>
    );
  };

  const common = {
    data,
    margin: { top: 8, right: 8, bottom: 0, left: 0 },
  };
  const grid = <CartesianGrid vertical={false} stroke="var(--grid)" />;
  const xAxis = (
    <XAxis dataKey="day" tickFormatter={xFormat} tick={AXIS} tickLine={false} axisLine={false} minTickGap={24} />
  );
  const yAxis = <YAxis tickFormatter={yFormat} tick={AXIS} tickLine={false} axisLine={false} width={56} />;
  const tooltip = (
    <Tooltip content={renderTooltip} cursor={kind === "bar" ? { fill: "var(--surface-2)" } : { stroke: "var(--border-strong)" }} />
  );
  const ref = reference ? (
    <ReferenceLine
      y={reference.value}
      stroke="var(--text-3)"
      strokeDasharray="4 4"
      label={{ value: reference.label, position: "insideTopRight", fontSize: 11, fill: "var(--text-2)" }}
    />
  ) : null;

  return (
    <div>
      {series.length > 1 && (
        <ul className="mb-2 flex flex-wrap gap-x-4 gap-y-1 text-xs text-ink-2">
          {series.map((s) => (
            <li key={s.key} className="flex items-center gap-1.5">
              <span className="inline-block h-0.5 w-3 rounded" style={{ background: s.color }} aria-hidden />
              {s.label}
            </li>
          ))}
        </ul>
      )}
      <ResponsiveContainer width="100%" height={height}>
        {kind === "bar" ? (
          <BarChart {...common} barCategoryGap={2}>
            {grid}
            {xAxis}
            {yAxis}
            {tooltip}
            {ref}
            {series.map((s) => (
              <Bar key={s.key} dataKey={s.key} name={s.label} fill={s.color} radius={[4, 4, 0, 0]} maxBarSize={28} />
            ))}
          </BarChart>
        ) : kind === "area" ? (
          <AreaChart {...common}>
            {grid}
            {xAxis}
            {yAxis}
            {tooltip}
            {ref}
            {series.map((s) => (
              <Area
                key={s.key}
                type="monotone"
                dataKey={s.key}
                name={s.label}
                stroke={s.color}
                strokeWidth={2}
                fill={s.color}
                fillOpacity={0.12}
                dot={false}
                activeDot={{ r: 4, strokeWidth: 2, stroke: "var(--surface)" }}
              />
            ))}
          </AreaChart>
        ) : (
          <LineChart {...common}>
            {grid}
            {xAxis}
            {yAxis}
            {tooltip}
            {ref}
            {series.map((s) => (
              <Line
                key={s.key}
                type="monotone"
                dataKey={s.key}
                name={s.label}
                stroke={s.color}
                strokeWidth={2}
                dot={false}
                connectNulls
                activeDot={{ r: 4, strokeWidth: 2, stroke: "var(--surface)" }}
              />
            ))}
          </LineChart>
        )}
      </ResponsiveContainer>
    </div>
  );
}
