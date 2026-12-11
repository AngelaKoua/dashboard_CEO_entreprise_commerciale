"use client";

import clsx from "clsx";
import { FileUp } from "lucide-react";
import { useMemo, useState } from "react";
import { importOrdersBatch } from "@ceo/backend/actions/integrations";
import { parseCsv } from "@ceo/backend/core/integrations/csv";
import {
  guessMapping,
  IMPORT_BATCH_SIZE,
  normalizeCsvRow,
  ORDER_FIELDS,
  REQUIRED_FIELDS,
  type ColumnMapping,
  type OrderField,
} from "@ceo/backend/core/integrations/normalize";
import { interpolate, type Dictionary } from "@/lib/i18n";

const control = "w-full rounded-lg border border-line bg-surface px-2.5 py-1.5 text-sm text-ink outline-none focus:border-brand";

interface Totals {
  inserted: number;
  updated: number;
  failed: number;
  missingFx: number;
  errors: { line: number; error: string }[];
}

export function CsvImporter({ t, sources, markets }: {
  t: Dictionary["integrations"];
  sources: { id: string; name: string }[];
  markets: { id: string; name: string }[];
}) {
  const [fileName, setFileName] = useState<string | null>(null);
  const [headers, setHeaders] = useState<string[]>([]);
  const [rows, setRows] = useState<string[][]>([]);
  const [mapping, setMapping] = useState<ColumnMapping>({});
  const [sourceId, setSourceId] = useState(sources[0]?.id ?? "");
  const [defaultMarket, setDefaultMarket] = useState("");
  const [dayFirst, setDayFirst] = useState(true);
  const [progress, setProgress] = useState<{ done: number; total: number } | null>(null);
  const [result, setResult] = useState<Totals | null>(null);
  const [error, setError] = useState<string | null>(null);

  const onFile = async (file: File | undefined) => {
    setResult(null);
    setError(null);
    if (!file) return;
    const text = await file.text();
    const parsed = parseCsv(text, 20_000);
    setFileName(file.name);
    setHeaders(parsed.headers);
    setRows(parsed.rows);
    setMapping(guessMapping(parsed.headers));
  };

  const checked = useMemo(() => rows.map((r) => normalizeCsvRow(r, mapping, { dayFirst })), [rows, mapping, dayFirst]);
  const validCount = checked.filter((c) => c.ok).length;
  const missingRequired = REQUIRED_FIELDS.filter((f) => mapping[f] == null);
  const busy = progress != null && progress.done < progress.total;

  const run = async () => {
    setError(null);
    setResult(null);
    const payload = rows.map((r, i) => ({
      line: i + 2,
      values: Object.fromEntries(
        ORDER_FIELDS.filter((f) => mapping[f] != null).map((f) => [f, r[mapping[f] as number] ?? ""]),
      ) as Partial<Record<OrderField, string>>,
    }));
    const totals: Totals = { inserted: 0, updated: 0, failed: 0, missingFx: 0, errors: [] };
    setProgress({ done: 0, total: payload.length });
    for (let i = 0; i < payload.length; i += IMPORT_BATCH_SIZE) {
      const res = await importOrdersBatch({
        integrationId: sourceId,
        defaultMarketId: defaultMarket || null,
        dayFirst,
        rows: payload.slice(i, i + IMPORT_BATCH_SIZE),
      });
      if (!res.ok) {
        setError(res.error);
        break;
      }
      totals.inserted += res.summary.inserted;
      totals.updated += res.summary.updated;
      totals.failed += res.summary.failed;
      totals.missingFx += res.summary.missingFx;
      totals.errors.push(...res.summary.errors);
      setProgress({ done: Math.min(payload.length, i + IMPORT_BATCH_SIZE), total: payload.length });
    }
    setResult(totals);
    setProgress(null);
  };

  if (sources.length === 0) return <p className="text-sm text-ink-3">{t.noCsvSource}</p>;

  return (
    <div className="space-y-5">
      <p className="text-sm text-ink-2">{t.importHelp}</p>

      <div className="grid gap-3 md:grid-cols-4">
        <label className="flex cursor-pointer items-center justify-center gap-2 rounded-lg border border-dashed border-line-strong px-3 py-2 text-sm font-medium text-ink hover:bg-surface-2 md:col-span-1">
          <FileUp className="size-4" aria-hidden />
          <span className="truncate">{fileName ?? t.chooseFile}</span>
          <input type="file" accept=".csv,text/csv,text/plain" className="sr-only" onChange={(e) => onFile(e.target.files?.[0])} />
        </label>
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-ink-2">{t.target}</span>
          <select value={sourceId} onChange={(e) => setSourceId(e.target.value)} className={control}>
            {sources.map((s) => (
              <option key={s.id} value={s.id}>
                {s.name}
              </option>
            ))}
          </select>
        </label>
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-ink-2">{t.defaultMarket}</span>
          <select value={defaultMarket} onChange={(e) => setDefaultMarket(e.target.value)} className={control}>
            <option value="">{t.noDefault}</option>
            {markets.map((m) => (
              <option key={m.id} value={m.id}>
                {m.name}
              </option>
            ))}
          </select>
        </label>
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-ink-2">{t.dateFormat}</span>
          <select value={dayFirst ? "d" : "m"} onChange={(e) => setDayFirst(e.target.value === "d")} className={control}>
            <option value="d">{t.dayFirst}</option>
            <option value="m">{t.monthFirst}</option>
          </select>
        </label>
      </div>

      {headers.length > 0 && (
        <>
          <div>
            <h3 className="mb-2 text-xs font-semibold tracking-wide text-ink-3 uppercase">{t.mapping}</h3>
            <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
              {ORDER_FIELDS.map((f) => (
                <label key={f} className="block">
                  <span className="mb-0.5 block text-xs text-ink-2">
                    {t.fields[f]}
                    {REQUIRED_FIELDS.includes(f) && <span className="ml-1 text-critical-text">* {t.required}</span>}
                  </span>
                  <select
                    value={mapping[f] ?? ""}
                    onChange={(e) => setMapping({ ...mapping, [f]: e.target.value === "" ? null : Number(e.target.value) })}
                    className={clsx(control, mapping[f] != null && "border-brand/50")}
                  >
                    <option value="">{t.notMapped}</option>
                    {headers.map((h, i) => (
                      <option key={`${h}-${i}`} value={i}>
                        {h || `#${i + 1}`}
                      </option>
                    ))}
                  </select>
                </label>
              ))}
            </div>
          </div>

          <div>
            <h3 className="mb-2 text-xs font-semibold tracking-wide text-ink-3 uppercase">
              {t.preview} · {interpolate(t.rows, { n: rows.length })} · <span className="text-good-text">{interpolate(t.valid, { n: validCount })}</span>
              {rows.length - validCount > 0 && <span className="text-critical-text"> · {interpolate(t.invalid, { n: rows.length - validCount })}</span>}
            </h3>
            <div className="overflow-x-auto rounded-lg border border-line">
              <table className="w-full text-xs">
                <thead className="bg-surface-2 text-ink-3">
                  <tr>
                    {["external_id", "ordered_at", "status", "total_amount", "market", "channel", "product_name"].map((f) => (
                      <th key={f} className="px-3 py-1.5 text-left font-medium whitespace-nowrap">
                        {t.fields[f as OrderField]}
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {checked.slice(0, 5).map((c, i) => (
                    <tr key={i} className="border-t border-line">
                      {c.ok ? (
                        <>
                          <td className="px-3 py-1.5 font-mono text-ink">{c.order.external_id}</td>
                          <td className="px-3 py-1.5 text-ink-2">{c.order.ordered_at.slice(0, 16).replace("T", " ")}</td>
                          <td className="px-3 py-1.5 text-ink-2">
                            {c.order.source_status ? `${c.order.source_status} → ` : ""}
                            <b>{c.order.status}</b>
                          </td>
                          <td className="px-3 py-1.5 text-ink-2 tabular">{c.order.total_amount ?? "—"}</td>
                          <td className="px-3 py-1.5 text-ink-2">{c.order.market ?? "—"}</td>
                          <td className="px-3 py-1.5 text-ink-2">{c.order.channel ?? "—"}</td>
                          <td className="px-3 py-1.5 text-ink-2">{c.order.item?.name ?? c.order.item?.sku ?? "—"}</td>
                        </>
                      ) : (
                        <td colSpan={7} className="px-3 py-1.5 text-critical-text">
                          {interpolate(t.line, { n: i + 2 })} : {c.error}
                        </td>
                      )}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-3">
            <button
              type="button"
              onClick={run}
              disabled={busy || validCount === 0 || missingRequired.length > 0 || !sourceId}
              className="rounded-lg bg-brand px-4 py-2 text-sm font-semibold text-white hover:opacity-90 disabled:opacity-50"
            >
              {interpolate(t.run, { n: validCount })}
            </button>
            {progress && (
              <span className="text-sm text-ink-2" role="status">
                {interpolate(t.importing, progress)}
              </span>
            )}
          </div>
        </>
      )}

      {error && <p className="rounded-md bg-critical/10 px-3 py-2 text-sm text-critical-text">{error}</p>}
      {result && (
        <div className="space-y-2 rounded-lg border border-line bg-surface-2/50 p-3 text-sm" role="status">
          <p className="font-medium text-ink">{interpolate(t.done, { inserted: result.inserted, updated: result.updated, failed: result.failed })}</p>
          {result.missingFx > 0 && <p className="text-warning-text">{interpolate(t.missingFx, { n: result.missingFx })}</p>}
          {result.errors.length > 0 && (
            <ul className="max-h-40 overflow-y-auto text-xs text-critical-text">
              {result.errors.map((e, i) => (
                <li key={i}>
                  {interpolate(t.line, { n: e.line })} : {e.error}
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
    </div>
  );
}
