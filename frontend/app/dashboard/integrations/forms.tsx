"use client";

import { Eye } from "lucide-react";
import { useActionState, useState } from "react";
import { addStatusMapping, createIntegration, type FormState } from "@ceo/backend/actions/integrations";
import type { Dictionary } from "@/lib/i18n";

const control = "rounded-lg border border-line bg-surface px-2.5 py-1.5 text-sm text-ink outline-none focus:border-brand";

export function NewSourceForm({ t }: { t: Dictionary["integrations"] }) {
  const [state, action, pending] = useActionState<FormState, FormData>(createIntegration, {});
  return (
    <form action={action} className="flex flex-wrap items-end gap-2">
      <label className="block">
        <span className="mb-1 block text-xs font-medium text-ink-2">{t.name}</span>
        <input name="name" required maxLength={80} className={control} />
      </label>
      <label className="block">
        <span className="mb-1 block text-xs font-medium text-ink-2">{t.provider}</span>
        <select name="provider" defaultValue="csv_import" className={control}>
          {Object.entries(t.providers).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
      </label>
      <button disabled={pending} className="rounded-lg bg-brand px-3 py-1.5 text-sm font-semibold text-white hover:opacity-90 disabled:opacity-60">
        {t.create}
      </button>
      {state.error && <span className="text-sm text-critical-text">{state.error}</span>}
    </form>
  );
}

export function MappingForm({ t, integrations, statuses, payments }: {
  t: Dictionary["integrations"];
  integrations: { id: string; name: string }[];
  statuses: Record<string, string>;
  payments: Record<string, string>;
}) {
  const [state, action, pending] = useActionState<FormState, FormData>(addStatusMapping, {});
  return (
    <form action={action} className="flex flex-wrap items-end gap-2">
      <label className="block">
        <span className="mb-1 block text-xs font-medium text-ink-2">{t.target}</span>
        <select name="integration_id" className={control}>
          {integrations.map((i) => (
            <option key={i.id} value={i.id}>
              {i.name}
            </option>
          ))}
        </select>
      </label>
      <label className="block">
        <span className="mb-1 block text-xs font-medium text-ink-2">{t.sourceStatus}</span>
        <input name="source_status" required maxLength={120} className={control} />
      </label>
      <label className="block">
        <span className="mb-1 block text-xs font-medium text-ink-2">{t.orderStatus}</span>
        <select name="order_status" className={control} defaultValue="">
          <option value="">{t.none}</option>
          {Object.entries(statuses).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
      </label>
      <label className="block">
        <span className="mb-1 block text-xs font-medium text-ink-2">{t.paymentStatus}</span>
        <select name="payment_status" className={control} defaultValue="">
          <option value="">{t.none}</option>
          {Object.entries(payments).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
      </label>
      <label className="flex items-center gap-1.5 pb-2 text-xs text-ink-2">
        <input type="checkbox" name="counts_as_contact_attempt" />
        {t.contactAttempt}
      </label>
      <button disabled={pending} className="rounded-lg border border-line px-3 py-1.5 text-sm font-medium text-ink hover:bg-surface-2 disabled:opacity-60">
        {t.add}
      </button>
      {state.error && <span className="text-sm text-critical-text">{state.error}</span>}
    </form>
  );
}

export function SecretField({ value, label }: { value: string; label: string }) {
  const [visible, setVisible] = useState(false);
  return (
    <span className="inline-flex items-center gap-2">
      <code className="rounded bg-surface-2 px-1.5 py-0.5 font-mono text-xs text-ink">{visible ? value : "•".repeat(24)}</code>
      {!visible && (
        <button type="button" onClick={() => setVisible(true)} className="inline-flex items-center gap-1 text-xs font-medium text-brand hover:underline">
          <Eye className="size-3.5" aria-hidden />
          {label}
        </button>
      )}
    </span>
  );
}
