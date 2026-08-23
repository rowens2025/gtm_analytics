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

---

*The company, agencies, contacts and deals in this project are invented. The data is generated
by a seeded script — same seed, same warehouse.*
