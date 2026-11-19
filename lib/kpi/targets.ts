// Objectifs configurés par l'entreprise (table kpi_targets).

export interface TargetRow {
  metric: string;
  market_id: string | null;
  period: string;
  target_value: number;
  valid_from: string;
  valid_to: string | null;
}

export interface Targets {
  /** Livraisons par jour */
  ordersDeliveredPerDay: number | null;
  /** Fraction (0.7 = 70 %) */
  deliveryRate: number | null;
  confirmationRate: number | null;
  /** Marge de contribution mensuelle, devise de base */
  contributionPerMonth: number | null;
}

/**
 * Sélectionne l'objectif applicable à une date : le plus récent valide, en
 * privilégiant un objectif spécifique au marché filtré s'il existe.
 */
export function resolveTargets(rows: TargetRow[], onDay: string, marketId: string | null = null): Targets {
  const pick = (metric: string): number | null => {
    const candidates = rows
      .filter(
        (r) =>
          r.metric === metric &&
          r.valid_from <= onDay &&
          (r.valid_to == null || r.valid_to >= onDay) &&
          (r.market_id == null || r.market_id === marketId),
      )
      .sort((a, b) => {
        const spec = Number(b.market_id != null) - Number(a.market_id != null);
        return spec !== 0 ? spec : b.valid_from.localeCompare(a.valid_from);
      });
    return candidates.length ? Number(candidates[0].target_value) : null;
  };
  const pct = (v: number | null) => (v == null ? null : v / 100);
  return {
    ordersDeliveredPerDay: pick("orders_delivered"),
    deliveryRate: pct(pick("delivery_rate")),
    confirmationRate: pct(pick("confirmation_rate")),
    contributionPerMonth: pick("contribution_margin"),
  };
}
