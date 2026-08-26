# GTM Analytics Warehouse

An end-to-end go-to-market analytics stack for an (unbranded) **government-operations SaaS
company** — permitting, licensing, case management, 311 service requests, asset tracking,
internal reporting. The product is deliberately generic; the interesting part is the
**go-to-market motion**, which is modelled the way public-sector software is actually sold:
procurement-driven, RFP and pilot heavy, long cycles, high ACV, fiscal-year seasonality, and
land-and-expand across neighbouring jurisdictions.

Everything downstream of the raw data is built here. The dashboard and chat agent that sit on
top live in the [powervisualize](https://powervisualize.com) site repo — this repo is the
**data layer**: generation, warehouse, transformation, semantic layer, orchestration.

```
RAW  (source-shaped, messy)           schemas: raw_salesforce, raw_marketing,
  Salesforce-like CRM                          raw_billing, raw_product, raw_ops, raw_geo
  Marketing platform export           loaded by data_generator/, NOT by dbt
  Billing / subscriptions
  Product usage events
        │  dbt sources + freshness
        ▼
STAGING (bronze)      gtm_staging       1:1, renamed, typed, deduped — views
        ▼
INTERMEDIATE (silver) gtm_intermediate  business logic, joins, SCD-2 from CDC logs
        ▼
MARTS (gold)          gtm_marts         star schema — dim_* / fct_* tables
        ▼
SEMANTIC LAYER        cube/             measures = the metrics, one definition each
        ▼
PRESENTATION          dashboard + RyAgent chat + remote MCP server
```

---

## Why the raw layer is messy on purpose

The generator emits data the way real source systems export it, not the way a warehouse wants
it: Salesforce objects in `CamelCase` with `__c` custom-field suffixes, marketing and billing
in `snake_case`, a handful of dates as free-text in mixed formats, inconsistent casing in
categoricals (`Municipal` vs `municipal`), nullable fields that are genuinely null, a few
duplicate rows, and some `$0`/negative amounts. **All business logic is built in dbt.** Nothing
gold is pre-seeded — if a number appears on the dashboard, a model computed it.

## Why history comes from change logs, not snapshots

dbt snapshots only capture change *going forward* from their first run — they cannot
retroactively reconstruct two years of history from one seed load. So the generator emits the
past as **CDC-style change events**:

| Source | What it records |
| --- | --- |
| `raw_salesforce.opportunity_field_history` | append-only stage-change log (`OldValue` → `NewValue`, `CreatedDate`) |
| `raw_salesforce.account_change_log` | effective-dated account attribute changes (segment, tier, funding source) |
| `raw_billing.subscription_line_items` | effective-dated adds, seat changes, cancellations |

dbt then **derives** the Type-2 tables from those logs with window functions
(`valid_from` / `valid_to` / `is_current`). Real `snapshots/` are also configured on the
current-state tables to demonstrate the pattern going forward — but the two years of history
that NRR and the daily pipeline snapshot depend on comes from modelling the change logs.

`valid_from` / `valid_to` are never pre-baked in raw.

## The joins that carry the model

```
opportunity            ⋈ account                     on AccountId
opportunity            ⋈ user ⋈ quota                on OwnerId, rep × fiscal period
opportunity            ⋈ opportunity_field_history   on OpportunityId   → stage history, time-in-stage
leads                  ⋈ opportunity                 on converted_opportunity_id → the funnel spine
opportunity_contact_role ⋈ contact ⋈ opportunity     → champion / economic buyer flags
subscription_line_items ⋈ products ⋈ account         → product-level ARR, then rolled to account-month
campaign_members       ⋈ leads ⋈ opportunity + ad_spend → attribution, CAC, campaign ROI
usage_events           ⋈ account                     → adoption, health score
account                ⋈ jurisdiction ⋈ adjacency    → the foothold model
everything             ⋈ date_spine                  → densified monthly/daily grains
```

## The foothold model

The hypothesis encoded in the data and then *measured back out of it*: a lead converts better
when the company already has live customers in **neighbouring jurisdictions**. Jurisdictions
have 2–8 neighbours; `fct_foothold` counts, **as of each date**, how many adjacent
jurisdictions were already live. `foothold_uplift` = p(win | foothold) ÷ p(win | no foothold),
computed from the marts — not hard-coded — and it feeds the forecast as a lever.

## Expansion, precisely

Product-level detail (which module, how many seats) is kept in raw and silver. It collapses to
one ARR number per account per month in `int_account_arr_monthly`, and each month-over-month
delta is classified in `int_arr_movement`:

| Bucket | Rule |
| --- | --- |
| New | account's first-ever non-zero ARR |
| Expansion | existing account, ARR up |
| Contraction | existing account, ARR down but still > 0 |
| Churn | ARR falls to zero |
| Reactivation | non-zero ARR returns after a churned month |

`New + Expansion − Contraction − Churn = Net New ARR`. **Expansion means existing customers
spending more — never new logos**, and new logos are excluded from NRR/GRR by construction,
because both measure a fixed starting cohort. A singular dbt test proves the buckets reconcile
exactly to the month-over-month `fct_arr_snapshot` delta.

## Market sizing, both halves

TAM is usually one invented number. Here it is two measured ones, because the inside and the
outside of the customer list are answered by different data and convert at different rates.

**Inside**, `int_module_whitespace` puts every paying agency against every catalogue module,
monthly. Unsold modules are priced at what comparable agencies actually paid *that month*, not
at list — nothing is sold at list, and across the base list understates the total by ~40%.
Thin cells widen their basis rather than fabricate, and say which basis they used. That gives
capture rate (**76%** of what current customers could pay us), capture velocity and a runway.

**Outside**, `int_jurisdiction_market` puts all **2,400 jurisdictions** on one grain: 405 billing,
67 lapsed, 328 worked but never won, 1,600 never contacted. Penetration is **17%**, and value
capture against the whole market is **23%**. The jurisdiction file carries no size attribute, so
every jurisdiction counts as one slot and nothing is population-weighted — stated in the metric
caveats rather than papered over.

The contrast is the point: **76% captured inside the base, 23% of the market**. Nearly finished
on one number and barely started on the other. `fct_jurisdiction_targets` ranks what is left on
the measured foothold effect, which doubles the municipal win rate and does nothing for state
agencies. Singular tests tie both halves back to `fct_arr_snapshot` — the customer count and the
ARR, to the cent.

## Repo layout

```
data_generator/   seeded Faker+numpy generator → loads raw_* into Neon
warehouse/        DDL for the raw schemas + the read-only role
dbt/gtm_warehouse/  staging → intermediate → marts, snapshots, tests, docs
cube/             Cube semantic layer (measures = the metrics) + metrics view
dags/             Airflow DAG that orchestrates the daily run
docs/             architecture notes, join map, metric catalogue
```

## Running it

```bash
pip install -r requirements.txt
cp .env.example .env          # paste your Neon connection string

python -m data_generator.generate --load       # ~2 years of raw data into Neon

cd dbt/gtm_warehouse
cp profiles.yml.example profiles.yml           # or export DBT_PROFILES_DIR
dbt deps && dbt build                          # staging → intermediate → marts + tests
dbt docs generate                              # lineage DAG

cd ../../cube && docker compose up             # Cube playground on :4000
```

Airflow plays the same role here that pipeline scheduling plays in a tool like Azure Synapse:
it doesn't transform anything, it decides *when and in what order* the transformation runs.

## The presentation layer

The dashboard, the chat agent and the MCP server live in the powervisualize site repo — this
repo is the data layer, that one is what reads it.

| | |
| --- | --- |
| Dashboard | `/data-projects/gtm-analytics-warehouse` |
| Semantic layer | `POST /api/gtm/query` — metric id + whitelisted filters, never SQL |
| Self-describing catalogue | `GET /api/gtm/meta` |
| Chat agent | `POST /api/gtm/chat` (SSE) |
| Remote MCP server | `POST /api/gtm-mcp` |

### Connecting an MCP client

The same eleven tools serve the in-app chat agent and any external client, which is the point:
the interface is not app-locked. In Claude Desktop or Cursor, add a custom connector pointing
at `https://<host>/api/gtm-mcp`. Set `GTM_MCP_TOKEN` in the environment to require a bearer
token; leave it unset and the server is open (fine for a portfolio demo, and marked as such
rather than dressed up as production auth).

Tools: `list_metrics`, `get_metric_definition`, `list_dimensions`, `query_metric`,
`drill_records`, `define_custom_metric`, `run_custom_metric`, `run_forecast`, `save_scenario`,
`list_scenarios`, `warehouse_status`. Resources: `metrics://catalog`, `lineage://dag`.

Worth trying, because they are the things a dashboard cannot do:

- *"Show me the actual deals stuck in Pilot for municipal agencies"* — returns the rows, each
  with the segment's own dwell norm beside it so the stuck flag is auditable rather than magic.
- *"Create a metric `municipal_win_rate`"* — validated against an allow-list of marts and
  columns, executed before it is stored, namespaced `custom__*`, and queryable immediately.
- *"What if municipal conversion went to 15%?"* — runs the shared forecast engine and reports
  the delta against a base case built entirely from measured history.

### Governance, enforced rather than asserted

- Query tools take a metric id and whitelisted filters. No SQL crosses the boundary, and every
  statement is parameterised.
- The connection is `gtm_readonly`: `select` on `gtm_marts` only. Raw and staging are not
  merely discouraged, they are ungranted — verified by probe in
  `scripts/setup_app_schema.py`, which also confirms the role cannot write the marts and
  cannot delete from the two tables it can write.
- `drill_records` is row-capped and can only order by whitelisted columns.
- Custom metric writes reach exactly two application-owned tables in `gtm_app`, deliberately
  outside dbt's control so a `dbt run` cannot drop them.

---

*The company, agencies, contacts and deals in this project are invented. The data is generated
by a seeded script — same seed, same warehouse.*
