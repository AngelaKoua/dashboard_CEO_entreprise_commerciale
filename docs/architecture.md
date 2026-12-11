# Architecture

## Vue d'ensemble

```mermaid
flowchart LR
  subgraph Sources
    CSV[Import CSV]
    WH[Webhooks<br/>boutique, transporteur, ERP]
  end
  subgraph Supabase["Supabase (PostgreSQL)"]
    RAW[(raw_records)]
    CORE[(orders, order_items,<br/>shipments, returns,<br/>marketing_spend, stock,<br/>cash_transactions…)]
    VIEWS[[Vues security_invoker<br/>v_order_economics…]]
    RPC[[RPC d'agrégation<br/>get_daily_metrics…]]
  end
  subgraph BE["backend/ (@ceo/backend)"]
    NORM[core/integrations<br/>normalisation]
    KPI[core/kpi<br/>moteur de KPI]
    SNAP[server/copilot-snapshot<br/>+ core/copilot/prompt]
  end
  subgraph FE["frontend/ (Next.js)"]
    PAGES[Pages dashboard]
  end
  LLM[(LLM compatible OpenAI<br/>Groq)]

  CSV --> NORM
  WH --> NORM
  NORM --> RAW
  NORM --> CORE
  CORE --> VIEWS --> RPC --> KPI
  KPI --> PAGES
  KPI --> SNAP --> LLM --> PAGES
```

## Frontend et backend

Le dépôt est un monorepo npm :

- `frontend/` (Next.js) s'occupe de l'affichage ;
- `backend/` (paquet `@ceo/backend`) regroupe la logique, les données, les Server Actions, les routes HTTP et le SQL.

Next.js compile le backend avec le frontend : il n'y a qu'un déploiement, et les Server Components lisent les données sans passer par une API REST. La frontière est vérifiée par ESLint et par `server-only`. Les règles sont dans le [README](../README.md#architecture), et les couches du backend (`core`, `server`, `actions`, `http`) dans le [README du backend](../backend/README.md).

## Choix de conception

### 1. Multi-entreprises par la base, pas par le code

Chaque table métier porte un `organization_id`. Les policies RLS (`backend/supabase/migrations/0008_rls.sql`) s'appuient sur des fonctions `SECURITY DEFINER` (`private.is_member`, `private.can_read_financials`…) qui lisent `memberships`. Les vues sont en `security_invoker` et les RPC en `SECURITY INVOKER` : une requête oubliée côté code ne peut pas faire fuiter les données d'une autre entreprise.

| Rôle | Opérationnel | Finance | Écriture |
|---|---|---|---|
| owner / admin | ✓ | ✓ | tout |
| manager | ✓ | — | opérationnel |
| analyst | ✓ | ✓ | — |
| member | ✓ (coûts masqués côté serveur) | — | — |

### 2. Un modèle de données générique

L'application d'origine avait une table par prestataire logistique et des règles codées en dur (pays, devise, coût de livraison fixe). Le nouveau modèle est générique :

- **une seule table `orders`** avec un cycle de vie normalisé (`pending → confirmed → shipped → delivered`, `cancelled`, `returned`), le paiement étant suivi à part ;
- **une table `status_mappings`** par source, qui traduit ses statuts vers le cycle normalisé ;
- **des référentiels configurables** : marchés, devises et taux historisés, canaux avec commission, transporteurs, entrepôts, objectifs, règles d'alerte ;
- **multi-devises** : chaque montant garde sa devise, plus un `fx_to_base` figé par trigger au moment de l'opération.

### 3. SQL pour agréger, TypeScript pour décider

- Les **RPC** (`0009`, `0011`) bornent la lecture à la période demandée et renvoient des agrégats par jour × marché × canal, dans un format compact (`jsonb`). Elles échappent ainsi à la limite de lignes de l'API.
- Le **moteur de KPI** (`backend/src/core/kpi/`) est fait de fonctions pures testées : taux, comparaisons à la période précédente, objectifs, classement des goulots d'étranglement, évaluation des règles d'alerte.

Le taux de livraison est mesuré sur les **événements** de la période : livraisons / (livraisons + retours). Une mesure par cohorte de commandes surestimerait les périodes récentes, dont les retours ne sont pas encore arrivés.

### 4. Intégrations : normaliser avant d'écrire

```mermaid
sequenceDiagram
  participant S as Source (CSV / webhook)
  participant N as core/integrations/normalize
  participant I as server/ingest
  participant DB as Supabase
  S->>N: lignes brutes
  N->>N: colonnes (FR/EN), montants, dates, statuts
  N->>I: commandes normalisées (ou erreurs par ligne)
  I->>DB: raw_records (upsert idempotent)
  I->>DB: marchés / canaux / clients / produits manquants
  I->>DB: orders (insertion ou mise à jour par external_id)
  I->>DB: sync_runs (bilan)
```

- **Import CSV.** Le séparateur et les colonnes sont détectés automatiquement, et la correspondance reste ajustable. Le fichier est découpé en lots côté navigateur ; chaque lot est **normalisé à nouveau côté serveur**, qui ne fait pas confiance au client. Réimporter un fichier met à jour les commandes existantes.
- **Webhook.** Le secret propre à chaque intégration est comparé à temps constant. C'est seulement ensuite que le client `service_role` écrit pour le compte de l'entreprise de l'intégration.

### 5. Copilot IA : le LLM ne calcule rien

1. `buildCopilotSnapshot` assemble un résumé déterministe : KPI des 30 derniers jours contre la période précédente, goulots classés, alertes, stock à risque, trésorerie. **Les données financières sont retirées avant l'appel** quand le rôle n'y a pas droit.
2. Le prompt système interdit d'inventer ou de recalculer un chiffre et demande de suivre l'ordre des priorités déjà calculé.
3. Le fournisseur est n'importe quelle API compatible OpenAI (Groq par défaut, palier gratuit), et la réponse est diffusée en streaming.
4. Pour le compte démo partagé, aucune conversation n'est enregistrée en base.

## Tests

| Suite | Contenu |
|---|---|
| `backend/src/core/kpi/kpi.test.ts` | Dates et périodes, métriques dérivées, séries, objectifs, goulots, alertes |
| `backend/src/core/integrations/integrations.test.ts` | CSV (guillemets, BOM, multilignes), détection des colonnes, montants FR/EN, dates, statuts |
| `backend/src/core/copilot/prompt.test.ts` | Règles du prompt, masquage des données financières |

Le SQL (migrations, données de démo, RLS) a été validé sur PostgreSQL (PGlite). Les tests y vérifiaient la cohérence entre RPC et vues, l'isolation entre entreprises et le comportement de chaque rôle.
