# Architecture

How raw source exports become a governed number on a dashboard, and why each
layer exists.

```
raw_salesforce   raw_marketing   raw_billing   raw_product   raw_ops   raw_geo
       │                                                                  
       │  dbt sources + freshness (_loaded_at)
       ▼
gtm_staging          19 views       1:1, renamed, typed, deduped, no business logic
       ▼
gtm_intermediate     13 tables      joins, SCD-2 from CDC, ARR resolution, foothold
       ▼
gtm_marts            21 tables      star schema: dim_* / fct_*
       ▼
cube/                6 views        measures = the metrics, defined once
       ▼
dashboard · RyAgent chat · remote MCP server
```

---

## Why each layer

**Staging** exists so that no other model ever has to know that `Amount`
sometimes arrives as `"$112,000.00"`, that `CloseDate` comes in four date
formats, or that `Contract_Type__c` is sometimes `"  MUNICIPAL "`. Every cleaning
rule is a macro in `macros/cleaning.sql`, applied once, visible in one place.
Views, not tables — the layer is a rename and a cast, and materialising it would
double the storage for no gain.

**Intermediate** is where the analytics engineering actually happens: the joins,
the window functions, the business rules. It is materialised as tables because
several of these models (`int_opportunity_enriched`, `int_arr_movement`) are read
by five or six downstream models each, and re-running the window functions per
reference is wasteful.

**Marts** are the star schema a BI tool or a semantic layer can trust: conformed
dimensions, facts at a declared grain, pre-computed flags so a consumer sums
rather than filters.

**Cube** is where a metric gets exactly one definition. `win_rate` on the
`opportunities` cube carries its own population filter, so it is not possible to
compute win rate over renewals by forgetting a `WHERE` clause in a dashboard.
That property is the entire argument for a semantic layer.

---

## The three decisions that shaped the model

### 1. History comes from change logs, not from snapshots

dbt snapshots compare today's source row to what was stored last time. They
capture change **going forward from their first run** and cannot reconstruct a
past they were not present for.

The two years of history this project needs — for NRR, for the daily pipeline
snapshot, for "what did this agency look like when the deal closed" — therefore
has to come from data that already encodes the past as events:

| Source | Encodes |
| --- | --- |
| `opportunity_field_history` | every stage transition, append-only |
| `account_change_log` | effective-dated attribute changes |
| `subscription_line_items` | effective-dated adds, seat changes, cancellations |

`int_account_scd` turns the change log into `valid_from` / `valid_to` /
`is_current` with window functions (a gaps-and-islands
last-observation-carried-forward, because Postgres has no `IGNORE NULLS`).
`valid_from` is **never pre-baked in raw** — deriving it is the point.

Real `snapshots/` are configured as well, on the current-state tables. Not as the
history source, but as the right tool for change that has not happened yet: from
the first run onward, drift is captured automatically, including on fields the
change log does not track. Reconstruct the past from events; capture the future
with snapshots.

### 2. Conversion metrics need a stated population

Win rate is the metric most easily made meaningless, and three separate
populations will corrupt it here:

- **The pre-window installed base.** 130 agencies were won before the marketing
  platform's retention window, so the CRM has the deal and no lead. They are 100%
  won by definition. Left in, they lift the no-foothold win rate from 11.4% to
  17.1% and erase the foothold effect entirely — the measured uplift collapses
  from 1.46x to 1.02x. This was found by comparing the warehouse against the
  generator's own parameters, which is exactly what that comparison is for.
- **Expansion and renewal deals**, which never ran the acquisition funnel and
  close at 90%+.
- **Deals too recent to have resolved.** Losses exit the funnel early; wins take
  the full cycle. Any window including fresh deals is biased downward. The
  maturity cutoff is per segment (p75 cycle × 1.6) because a 120-day municipal
  motion and a 210-day military one cannot share a threshold.

All three are encoded in `int_opportunity_enriched.is_conversion_measurable`
rather than left as a query convention someone will forget.

Pipeline and bookings models deliberately do **not** apply this filter. A renewal
is real revenue. It is conversion measurement, and only conversion measurement,
that needs a population which actually ran the funnel.

### 3. The foothold has to be measured as of the date

The hypothesis — a lead converts better when neighbouring jurisdictions are
already live — is only testable if "already live" means *on that day*. Written
against the current customer list it becomes hindsight and would report an uplift
whether or not one existed.

`int_foothold` joins each entity's jurisdiction to its neighbours, then to
`int_customer_windows` with `first_live_date <= measured_on < live_through`.

Leads and opportunities are measured **separately**, and that is not redundant.
Most leads never become an opportunity, so inheriting the flag from a converted
deal would mean the footholded population contained only converted leads — and
every upstream funnel rate for footholded leads would come out at exactly 100%.
That happened during the build and it looks entirely plausible in a chart.

Measured result: pooled uplift **1.46x**, Municipal **2.01x**, against 1.5x/1.2x
configured in the generator. Nothing downstream hard-codes an uplift — if the
effect were absent, `fct_foothold` would report ~1.0x and the forecast lever
would correctly do nothing.

---

## The ARR chain

Three models, each doing one thing:

**`int_account_arr_monthly`** expands product-level line items across a monthly
spine. The join boundaries are the whole trick:

```sql
effective_date <= month_start and (end_date is null or end_date > month_start)
```

A seat change ends the old line on the 1st and opens the replacement the same
day. Strict `>` on `end_date` and `<=` on `effective_date` means the change month
picks up the new line and not the old one. Get either boundary wrong and every
change month either double-counts or drops the account — which surfaces
downstream as a phantom expansion or a phantom churn, at which point it is very
hard to trace.

Product detail stops here. From this model on, an account has one ARR number.

**`int_arr_movement`** compares each account to its own prior month with `LAG()`
and buckets the delta. The grid is **densified** from each account's first ARR
month to the analysis month — without that, an account that stops paying simply
stops appearing and its churn is never recorded. That is the single most common
reason an ARR bridge fails to tie out.

**`fct_retention_bridge`** decomposes retention on a fixed starting cohort:

```
NRR = 100% + expansion% − contraction% − churn%
GRR = 100%              − contraction% − churn%
```

Because all three components share the same denominator they are additive, so
"is NRR healthy because of expansion or low churn" has a numeric answer. Measured
here: Military 118.1% (+23.2 expansion, −5.0 contraction, −0.0 churn →
*expansion-led*); Municipal 83.4% (+7.5, −6.6, −17.6 → *at-risk*).

A singular test proves the buckets reconcile to the snapshot delta, and a second
proves GRR never exceeds 100% and NRR equals its components.

---

## Grain, stated

| Model | Grain |
| --- | --- |
| `fct_opportunities` | opportunity |
| `fct_opportunity_stage_history` | opportunity × stage occupied |
| `fct_pipeline_snapshot` | date × opportunity, daily, open days only |
| `fct_arr_snapshot` | account × month |
| `fct_arr_movement` | account × month |
| `fct_retention_bridge` | cohort month × dimension slice |
| `fct_funnel` | lead cohort month × contract type × foothold × source |
| `fct_segment_funnel` | contract type × foothold |
| `fct_stage_conversion` | contract type × foothold × stage |
| `fct_pipeline_weighted` | open opportunity |
| `fct_customer_acquisition` | acquired account |
| `fct_marketing_performance` | campaign × month |
| `fct_product_usage` | account × month |
| `fct_expansion_leaderboard` | customer account |
| `fct_foothold` | contract type |

Two grains that are easy to misuse: `fct_arr_snapshot.arr` is only meaningful
**within a single month** (summing across months double-counts the same
subscription), and `fct_pipeline_snapshot.open_pipeline` is only meaningful **at
a single snapshot date** for the same reason. `pipeline_created` on that cube is
filtered to the creation day precisely so it *is* safe to sum across dates.

---

## Documented judgement calls

Places where more than one answer is defensible and the choice is stated rather
than buried:

- **First-touch attribution** is the default for CAC. In a procurement-driven
  motion the campaign that first surfaced an agency does the expensive work; the
  last touch before conversion is usually a nurture email taking credit for
  someone else's pipeline. Last touch is computed alongside so the two can be
  compared rather than argued about.
- **Sales cost allocation** in `fct_customer_acquisition` splits the rep's
  monthly expense evenly across their wins that month. Time-weighting would be
  better in principle but there is no activity data to support it, and an evenly
  split number that is documented beats a weighted number with invented weights.
  Consequence: per-customer CAC sums to less than period CAC, because lost deals'
  costs are not pushed onto winners. Period CAC stays the board number.
- **`fct_pipeline_snapshot` covers 12 months at daily grain**, not all history. A
  full daily cross join over every deal's whole life is an order of magnitude
  larger for no analytical gain.
- **Health score weights** (40% utilisation / 30% breadth / 30% momentum) are a
  judgement, not a fitted model. Momentum is included because usage decays for
  months before a non-renewal — a score built only on utilisation stays green
  until the account is already gone.
- **78% gross margin** is assumed for CAC payback. Stated in the model, in
  `dim_metrics`, and here.

---

## Orchestration

`dags/gtm_analytics_dag.py` runs daily at 05:15 UTC:

```
land_raw → dbt_source_freshness → dbt_snapshot → dbt_run → dbt_test
                                                              ├→ dbt_docs_generate
                                                              └→ cube_refresh
                                                                     → publish_ready
```

Snapshots run **before** `dbt run`, not after: they read the source as it is now,
and running them afterwards would miss a same-day change the models had already
consumed. Freshness warns but does not fail — yesterday's data modelled correctly
beats no refresh. `dbt_test` is the gate and does not retry, because a failing
test is a real failure and repeating it just wastes the window.

Airflow transforms nothing. It decides when and in what order, and what happens
when a step fails — the same role pipeline scheduling plays in Azure Synapse.
