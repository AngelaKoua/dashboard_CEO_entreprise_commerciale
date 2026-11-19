// =============================================================================
// Analyse des goulots d'étranglement (déterministe, sans IA).
// Pour chaque étape du chemin commande → confirmation → livraison, estime combien
// de livraisons quotidiennes supplémentaires apporterait l'atteinte de l'objectif,
// puis classe les priorités. Les marchés à marge négative sont aussi remontés.
// Ces résultats alimenteront le Copilot IA, qui ne fait que les reformuler.
// =============================================================================

import type { Kpis, Totals } from "./metrics";
import { computeKpis } from "./metrics";
import type { Targets } from "./targets";

export type BottleneckKind = "confirmation" | "delivery" | "volume" | "unprofitable";

export interface Bottleneck {
  kind: BottleneckKind;
  /** Livraisons quotidiennes perdues (estimation) — sert au classement */
  impactPerDay: number;
  current: number;
  target: number;
  /** Commandes supplémentaires nécessaires par jour (volume) */
  extraOrdersPerDay?: number;
  marketId?: string;
  contribution?: number;
}

export interface BottleneckInput {
  kpis: Kpis;
  days: number;
  targets: Targets;
  /** Totaux par marché, pour détecter les marchés non rentables */
  byMarket?: Map<string, Totals>;
  /** Seuil minimal d'impact pour remonter une priorité (livraisons/jour) */
  minImpact?: number;
  /** false : les marges ne sont pas visibles par l'utilisateur */
  includeFinancials?: boolean;
}

export function analyzeBottlenecks({
  kpis,
  days,
  targets,
  byMarket,
  minImpact = 0.5,
  includeFinancials = true,
}: BottleneckInput): Bottleneck[] {
  const out: Bottleneck[] = [];
  if (days <= 0 || kpis.created === 0) return out;

  const createdPerDay = kpis.created / days;
  const conf = kpis.confirmationRate ?? 0;
  const deliv = kpis.deliveryRate ?? 0;
  // Part des commandes confirmées qui partent effectivement en livraison
  const shipShare = kpis.confirmed > 0 ? kpis.shipped / kpis.confirmed : 0;

  if (targets.confirmationRate != null && conf < targets.confirmationRate) {
    const impact = createdPerDay * (targets.confirmationRate - conf) * shipShare * deliv;
    if (impact >= minImpact) {
      out.push({ kind: "confirmation", impactPerDay: impact, current: conf, target: targets.confirmationRate });
    }
  }

  if (targets.deliveryRate != null && deliv < targets.deliveryRate) {
    const resolvedPerDay = (kpis.deliveries + kpis.returns) / days;
    const impact = resolvedPerDay * (targets.deliveryRate - deliv);
    if (impact >= minImpact) {
      out.push({ kind: "delivery", impactPerDay: impact, current: deliv, target: targets.deliveryRate });
    }
  }

  if (targets.ordersDeliveredPerDay != null) {
    const deliveriesPerDay = kpis.deliveries / days;
    const gap = targets.ordersDeliveredPerDay - deliveriesPerDay;
    // L'écart de volume restant après correction des taux de conversion
    const conversionGains = out.reduce((s, b) => s + b.impactPerDay, 0);
    const residual = gap - conversionGains;
    const endToEnd = kpis.endToEndRate ?? 0;
    if (residual >= minImpact && endToEnd > 0) {
      out.push({
        kind: "volume",
        impactPerDay: residual,
        current: deliveriesPerDay,
        target: targets.ordersDeliveredPerDay,
        extraOrdersPerDay: residual / endToEnd,
      });
    }
  }

  if (includeFinancials && byMarket) {
    for (const [marketId, totals] of byMarket) {
      const k = computeKpis(totals);
      if (marketId && k.revenue > 0 && k.contribution < 0) {
        out.push({
          kind: "unprofitable",
          // Classé après les étapes du funnel, par ampleur de la perte
          impactPerDay: 0,
          current: k.contribution,
          target: 0,
          marketId,
          contribution: k.contribution,
        });
      }
    }
  }

  return out.sort((a, b) => {
    if (a.kind === "unprofitable" && b.kind === "unprofitable") return (a.contribution ?? 0) - (b.contribution ?? 0);
    if (a.kind === "unprofitable") return 1;
    if (b.kind === "unprofitable") return -1;
    return b.impactPerDay - a.impactPerDay;
  });
}
