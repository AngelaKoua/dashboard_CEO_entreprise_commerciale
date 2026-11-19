// =============================================================================
// Évaluation des règles d'alerte (table alert_rules) — fonctions pures.
// Les métriques « funnel / finance » sont calculées sur la fenêtre glissante de
// la règle ; les métriques « instantanées » (stock, cash, créances) sont fournies
// par l'appelant.
// =============================================================================

import { addDays } from "../dates";
import { computeKpis, filterRows, sumRows, type MetricRow } from "./metrics";

export type Severity = "info" | "warning" | "critical";
export type Operator = "lt" | "lte" | "gt" | "gte" | "drop_pct" | "rise_pct";

export interface AlertRule {
  id: string;
  name: string;
  metric: string;
  market_id: string | null;
  operator: Operator;
  threshold: number;
  window_days: number;
  severity: Severity;
  is_enabled: boolean;
}

export interface Snapshot {
  /** Couverture de stock la plus faible parmi les produits vendus (jours) */
  stock_coverage_days?: number | null;
  cash_in_transit?: number | null;
  receivables_overdue?: number | null;
}

export interface EvaluatedRule {
  rule: AlertRule;
  value: number | null;
  /** Valeur de la fenêtre précédente (opérateurs drop_pct / rise_pct) */
  previous: number | null;
  triggered: boolean;
  /** Les taux sont exprimés en % (0–100) pour être comparables aux seuils saisis */
  unit: "pct" | "money" | "number" | "ratio" | "days";
}

export const METRIC_UNITS: Record<string, EvaluatedRule["unit"]> = {
  delivery_rate: "pct",
  confirmation_rate: "pct",
  return_rate: "pct",
  contribution_margin: "money",
  roas: "ratio",
  cpa: "money",
  orders_delivered: "number",
  stock_coverage_days: "days",
  cash_in_transit: "money",
  receivables_overdue: "money",
};

function windowValue(metric: string, rows: MetricRow[], days: number): number | null {
  const k = computeKpis(sumRows(rows));
  const pct = (v: number | null) => (v == null ? null : v * 100);
  switch (metric) {
    case "delivery_rate":
      return pct(k.deliveryRate);
    case "confirmation_rate":
      return pct(k.confirmationRate);
    case "return_rate":
      return pct(k.returnRate);
    case "contribution_margin":
      return k.revenue > 0 || k.spend > 0 ? k.contribution : null;
    case "roas":
      return k.roas;
    case "cpa":
      return k.cpa;
    case "orders_delivered":
      return days > 0 ? k.deliveries / days : null;
    default:
      return null;
  }
}

function compare(op: Operator, value: number, threshold: number, previous: number | null): boolean {
  switch (op) {
    case "lt":
      return value < threshold;
    case "lte":
      return value <= threshold;
    case "gt":
      return value > threshold;
    case "gte":
      return value >= threshold;
    case "drop_pct":
      return previous != null && previous !== 0 && ((previous - value) / Math.abs(previous)) * 100 >= threshold;
    case "rise_pct":
      return previous != null && previous !== 0 && ((value - previous) / Math.abs(previous)) * 100 >= threshold;
  }
}

/**
 * @param rows   lignes quotidiennes couvrant au moins 2 × window_days avant `today`
 * @param today  dernier jour inclus (fuseau de l'organisation)
 */
export function evaluateRules(
  rules: AlertRule[],
  rows: MetricRow[],
  today: string,
  snapshot: Snapshot = {},
): EvaluatedRule[] {
  return rules
    .filter((r) => r.is_enabled)
    .map((rule) => {
      const unit = METRIC_UNITS[rule.metric] ?? "number";
      let value: number | null;
      let previous: number | null = null;

      if (rule.metric in snapshot || ["stock_coverage_days", "cash_in_transit", "receivables_overdue"].includes(rule.metric)) {
        value = snapshot[rule.metric as keyof Snapshot] ?? null;
      } else {
        // Exclut le jour en cours (incomplet) de la fenêtre
        const to = addDays(today, -1);
        const from = addDays(to, -(rule.window_days - 1));
        const scoped = { marketId: rule.market_id };
        value = windowValue(rule.metric, filterRows(rows, { ...scoped, from, to }), rule.window_days);
        const prevTo = addDays(from, -1);
        const prevFrom = addDays(prevTo, -(rule.window_days - 1));
        previous = windowValue(rule.metric, filterRows(rows, { ...scoped, from: prevFrom, to: prevTo }), rule.window_days);
      }

      const triggered = value != null && compare(rule.operator, value, Number(rule.threshold), previous);
      return { rule, value, previous, triggered, unit };
    })
    .sort((a, b) => {
      const rank = (e: EvaluatedRule) => (e.triggered ? (e.rule.severity === "critical" ? 0 : e.rule.severity === "warning" ? 1 : 2) : 3);
      return rank(a) - rank(b);
    });
}

/** Plus grande fenêtre utilisée par les règles (pour dimensionner la requête). */
export function maxWindow(rules: AlertRule[]): number {
  return rules.reduce((m, r) => Math.max(m, r.window_days), 7);
}
