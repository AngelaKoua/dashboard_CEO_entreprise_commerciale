"use client";

import { useActionState, useTransition, useState } from "react";
import { createOrganization, joinDemo, type ActionState } from "@ceo/backend/actions/account";
import type { Dictionary, Locale } from "@/lib/i18n";

const input =
  "w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink outline-none focus:border-brand";

const CURRENCIES = ["EUR", "USD", "GBP", "CHF", "CAD", "XOF", "XAF", "MAD", "NGN", "GHS", "KES", "ZAR", "TND", "DZD", "EGP", "AED", "BRL", "MXN", "INR"];
const TIMEZONES = [
  "Europe/Paris", "Europe/London", "Europe/Brussels", "Europe/Zurich", "Africa/Abidjan", "Africa/Dakar", "Africa/Douala",
  "Africa/Casablanca", "Africa/Lagos", "Africa/Nairobi", "Africa/Johannesburg", "America/New_York", "America/Toronto",
  "America/Los_Angeles", "America/Sao_Paulo", "Asia/Dubai", "Asia/Kolkata", "UTC",
];

export function CreateOrgForm({ t, createLabel, locale }: { t: Dictionary["onboarding"]; createLabel: string; locale: Locale }) {
  const [state, action, pending] = useActionState<ActionState, FormData>(createOrganization, {});
  return (
    <form action={action} className="mt-4 space-y-3">
      <input type="hidden" name="locale" value={locale} />
      <label className="block">
        <span className="mb-1 block text-xs font-medium text-ink-2">{t.orgName}</span>
        <input name="name" required maxLength={80} className={input} />
      </label>
      <div className="grid grid-cols-2 gap-3">
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-ink-2">{t.baseCurrency}</span>
          <select name="currency" defaultValue={locale === "fr" ? "EUR" : "USD"} className={input}>
            {CURRENCIES.map((c) => (
              <option key={c}>{c}</option>
            ))}
          </select>
        </label>
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-ink-2">{t.industry}</span>
          <select name="industry" defaultValue="ecommerce" className={input}>
            {Object.entries(t.industries).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
        </label>
      </div>
      <label className="block">
        <span className="mb-1 block text-xs font-medium text-ink-2">{t.timezone}</span>
        <select name="timezone" defaultValue="Europe/Paris" className={input}>
          {TIMEZONES.map((z) => (
            <option key={z}>{z}</option>
          ))}
        </select>
      </label>
      {state.error && <p className="text-sm text-critical-text">{state.error}</p>}
      <button
        disabled={pending}
        className="w-full rounded-lg bg-brand px-3 py-2 text-sm font-semibold text-white hover:opacity-90 disabled:opacity-60"
      >
        {createLabel}
      </button>
    </form>
  );
}

export function JoinDemoButton({ label, unavailable }: { label: string; unavailable: string }) {
  const [pending, startTransition] = useTransition();
  const [error, setError] = useState<string | null>(null);
  return (
    <div className="mt-4">
      <button
        type="button"
        disabled={pending}
        onClick={() =>
          startTransition(async () => {
            const res = await joinDemo();
            if (res?.error) setError(res.error === "demo_unavailable" ? unavailable : res.error);
          })
        }
        className="w-full rounded-lg border border-line px-3 py-2 text-sm font-semibold text-ink hover:bg-surface-2 disabled:opacity-60"
      >
        {label}
      </button>
      {error && <p className="mt-2 text-sm text-critical-text">{error}</p>}
    </div>
  );
}
