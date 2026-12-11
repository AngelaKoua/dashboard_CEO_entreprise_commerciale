/** Langues prises en charge. Les textes traduits vivent dans le frontend (frontend/lib/i18n). */
export type Locale = "fr" | "en";
export const LOCALES: Locale[] = ["fr", "en"];
export const LOCALE_COOKIE = "locale";

export function isLocale(value: unknown): value is Locale {
  return value === "fr" || value === "en";
}
