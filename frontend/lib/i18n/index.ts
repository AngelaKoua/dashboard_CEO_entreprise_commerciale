import type { Locale } from "@ceo/backend/core/locale";
import { en } from "./en";
import { fr, type Dictionary } from "./fr";

export { isLocale, LOCALE_COOKIE, LOCALES, type Locale } from "@ceo/backend/core/locale";

export function getDictionary(locale: Locale): Dictionary {
  return locale === "en" ? en : fr;
}

/** Remplace les {variables} d'un libellé. */
export function interpolate(template: string, vars: Record<string, string | number> = {}): string {
  return template.replace(/\{(\w+)\}/g, (_, key: string) => (key in vars ? String(vars[key]) : `{${key}}`));
}

export type { Dictionary };
