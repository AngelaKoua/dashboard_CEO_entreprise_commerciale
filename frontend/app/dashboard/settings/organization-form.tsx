"use client";

import { useActionState } from "react";
import { updateOrganization, type ActionState } from "@ceo/backend/actions/account";
import type { Dictionary } from "@/lib/i18n";

const input =
  "w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink outline-none focus:border-brand disabled:bg-surface-2 disabled:text-ink-3";

export function OrganizationForm({ org, t, disabled }: {
  org: { name: string; timezone: string; brand_color: string; default_locale: string; base_currency: string };
  t: Dictionary["settings"] & { save: string; saved: string };
  disabled: boolean;
}) {
  const [state, action, pending] = useActionState<ActionState, FormData>(updateOrganization, {});
  return (
    <form action={action} className="space-y-3">
      <fieldset disabled={disabled} className="space-y-3">
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-ink-2">{t.name}</span>
          <input name="name" defaultValue={org.name} required className={input} />
        </label>
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="mb-1 block text-xs font-medium text-ink-2">{t.timezone}</span>
            <input name="timezone" defaultValue={org.timezone} className={input} />
          </label>
          <label className="block">
            <span className="mb-1 block text-xs font-medium text-ink-2">{t.baseCurrency}</span>
            <input value={org.base_currency} readOnly disabled className={input} />
          </label>
          <label className="block">
            <span className="mb-1 block text-xs font-medium text-ink-2">{t.defaultLocale}</span>
            <select name="default_locale" defaultValue={org.default_locale} className={input}>
              <option value="fr">Français</option>
              <option value="en">English</option>
            </select>
          </label>
          <label className="block">
            <span className="mb-1 block text-xs font-medium text-ink-2">{t.brandColor}</span>
            <input name="brand_color" type="color" defaultValue={org.brand_color} className="h-[38px] w-full cursor-pointer rounded-lg border border-line bg-surface p-1" />
          </label>
        </div>
      </fieldset>
      {!disabled && (
        <div className="flex items-center gap-3">
          <button disabled={pending} className="rounded-lg bg-brand px-4 py-2 text-sm font-semibold text-white hover:opacity-90 disabled:opacity-60">
            {t.save}
          </button>
          {state.ok && <span className="text-sm text-good-text">{t.saved}</span>}
          {state.error && <span className="text-sm text-critical-text">{state.error}</span>}
        </div>
      )}
    </form>
  );
}
