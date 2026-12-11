import "server-only";
import { getAppContext } from "@ceo/backend/server/context";
import { cache } from "react";
import { createFormatter } from "./format";
import { getDictionary } from "./i18n";

export { getLocale } from "@ceo/backend/server/context";

/**
 * Contexte d'une page du dashboard : le contexte du backend (utilisateur, entreprise,
 * rôle, droits) complété par ce qui sert à l'affichage — traductions et formateurs.
 */
export const getPageContext = cache(async () => {
  const ctx = await getAppContext();
  return {
    ...ctx,
    dict: getDictionary(ctx.locale),
    fmt: createFormatter(ctx.locale, ctx.org.base_currency, ctx.org.timezone),
  };
});

export type PageContext = Awaited<ReturnType<typeof getPageContext>>;
