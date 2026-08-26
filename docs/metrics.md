# Metric catalogue

73 metrics across eight families, defined once in
`dbt/gtm_warehouse/seeds/metric_definitions.csv` and materialised as
`gtm_marts.dim_metrics`.

Every metric carries nine fields. The two that matter most are the last two:

| Field | Why it exists |
| --- | --- |
| `metric_key` | Stable join key. Never renamed. |
| `plain_english_definition` | One sentence an executive reads without asking a follow-up. |
| `technical_definition` | Precise enough for an analyst to reimplement. |
| `formula` | The arithmetic, as text. |
| `numerator_description` / `denominator_description` | What is actually being divided. |
| `format_type` | `currency` / `percent` / `integer` / `days` / `ratio`. |
| **`includes`** | What is in scope. |
| **`excludes`** | What is out of scope. |

Most metric arguments are not about the formula. Two people agree that NRR is
`(start + expansion − contraction − churn) / start` and still produce different
numbers, because one of them let new logos into the cohort. `includes` and
`excludes` are where that disagreement gets settled before it happens.

The chat agent and the MCP `get_metric_definition` tool read this table directly,
so the definition a stakeholder is told is the definition the warehouse
implements — they cannot drift, because there is only one of them.

---

## Families

| Family | Count | Covers |
| --- | --- | --- |
| Revenue & retention | 19 | ARR, MRR, the five movement buckets, NRR/GRR and their decomposition, logo churn, renewal rate, SaaS quick ratio |
| Pipeline | 13 | Win rate, pipeline created/open/coverage, weighted pipeline, stage conversion, `p_win_from_stage`, cycle length, ACV, time in stage |
| Marketing | 9 | Funnel conversion at each step, cost per lead, campaign ROI, foothold uplift and footholded-lead share |
| Market & white space | 9 | Unsold modules inside the customer list, priced at realised peer rates: white space ARR, expansion headroom, attach rate, capture rate and velocity, months to saturation |
| Market & penetration | 6 | The jurisdiction universe outside it: penetration, coverage, untouched jurisdictions, total market value, value capture rate, footholded targets |
| Efficiency | 8 | CAC (period and per customer), payback, LTV, LTV:CAC, magic number, Rule of 40, quota attainment |
| Product & customer success | 4 | Active accounts, feature adoption, health score, NPS |
| Forecast | 5 | Forecast new/total ARR, bookings, forward NRR, scenario delta |

---

## Metrics defined but not available

Two rows carry `is_available = false`. They are in the catalogue because they are
part of the standard GTM vocabulary and someone will ask for them — better to
answer "defined, not instrumented, here is what it would need" than to have the
metric silently missing.

| Metric | Missing |
| --- | --- |
| `nps` | No survey source is wired in. Would need a relationship-survey feed at account grain. |
| `rule_of_40` | ARR growth is available; operating margin is not — there is no P&L in scope, only S&M expense. |

Anything the UI or an agent surfaces should respect this flag rather than
rendering a confident zero.

---

## Custom metrics

Metrics created at runtime through the MCP `define_custom_metric` tool land in
`gtm_app.custom_metric_expressions`, **not** in the dbt seed.

That separation is deliberate. If dbt managed the table, every run would drop and
recreate it and every runtime-defined metric would vanish overnight. `gtm_app` is
owned by the application; `gtm_marts` is owned by dbt.

Custom metrics are:

- **namespaced** `custom__*`, enforced by a check constraint, so a governed
  metric is always distinguishable from an ad-hoc one in any listing;
- **allow-list validated** — the tool accepts a source view and a measure
  expression, both checked against the marts and columns the layer permits. No
  arbitrary SQL, no rogue joins;
- **written by the read-only role**, which has `insert`/`update` on exactly two
  tables and `select` everywhere else in `gtm_marts`. The governance claim holds
  at the connection level, not just in application code.

The semantic layer unions curated and custom metrics at query time, so a
custom metric is queryable through the same interface the moment it is created.

---

## Reading a rate safely

Every conversion and retention model carries `sample_size`, and several carry
`is_reliable` (≥30 observations) and `fallback_used`.

This is not decoration. `fct_segment_funnel` has ten cells (five contract types ×
foothold), and the smallest has 78 closed deals against the largest at 790. A
17.0% win rate on 94 deals and a 9.4% win rate on 790 deals do not deserve the
same confidence, and a dashboard that renders them identically is inviting a bad
decision.

Where a cell is too thin, the reported rate falls back to the contract-type rate
and then to the global rate, and `fallback_used` says which — so a number is
never silently borrowed from a different population.
