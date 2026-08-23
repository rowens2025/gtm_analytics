-- Grain: date x opportunity, daily, for every day a deal was open.
--
-- You cannot reconstruct "what did pipeline look like last Tuesday" from a live
-- opportunity table — the current record only knows where the deal is *now*. So
-- the snapshot is rebuilt from the stage history: for each day, the stage the
-- deal was actually sitting in on that day.
--
-- This is what makes pipeline creation, coverage and slippage measurable over
-- time, and it is the reason the stage-change log had to be modelled properly.
--
-- Scope: the trailing snapshot_months window and open days only. A full daily
-- cross join over every deal's whole life would be an order of magnitude larger
-- for no analytical gain — closed deals are already in fct_opportunities, and
-- nobody asks about pipeline composition three years ago at daily grain.
-- Incremental so a daily run appends one day rather than rebuilding the window.

{{ config(
    materialized='incremental',
    unique_key='pipeline_snapshot_key',
    incremental_strategy='delete+insert',
    indexes=[
      {'columns': ['snapshot_date']},
      {'columns': ['opportunity_id']}
    ]
) }}

{% set snapshot_months = 12 %}

with calendar as (

    select date_day as snapshot_date
    from {{ ref('int_date_spine') }}
    where date_day >= (date_trunc('month', {{ analysis_end_date() }})
                       - interval '{{ snapshot_months }} months')::date
      and date_day <= {{ analysis_end_date() }}

    {% if is_incremental() %}
      and date_day > (select coalesce(max(snapshot_date), '1900-01-01') from {{ this }})
    {% endif %}

),

opportunities as (

    select * from {{ ref('int_opportunity_enriched') }}

),

stage_history as (

    select
        opportunity_id,
        stage_name,
        entered_at::date                                        as entered_on,
        coalesce(exited_at::date, date '9999-12-31')            as exited_on
    from {{ ref('int_opportunity_stage_history') }}
    where not is_terminal_stage

),

-- One row per open day per deal, carrying the stage it was in that day.
open_days as (

    select
        c.snapshot_date,
        o.opportunity_id,
        h.stage_name                                            as stage_on_date
    from calendar c
    join opportunities o
      on o.created_date <= c.snapshot_date
     and (o.close_date is null or o.close_date > c.snapshot_date)
    join stage_history h
      on h.opportunity_id = o.opportunity_id
     and h.entered_on <= c.snapshot_date
     and h.exited_on  >  c.snapshot_date

)

select
    {{ dbt_utils.generate_surrogate_key(['d.snapshot_date', 'd.opportunity_id']) }} as pipeline_snapshot_key,
    d.snapshot_date,
    d.snapshot_date                                             as date_key,
    d.opportunity_id                                            as opportunity_key,
    d.opportunity_id,
    o.account_id                                                as account_key,
    o.rep_id                                                    as rep_key,

    d.stage_on_date                                             as stage_name,
    o.contract_type,
    o.segment,
    o.region,
    o.funding_source,
    o.team,
    o.rep_name,
    o.procurement_type,
    o.lead_source,
    o.has_foothold,
    o.opportunity_type,

    o.amount                                                    as open_amount,
    o.created_date,
    (d.snapshot_date - o.created_date)                          as days_open_on_date,
    o.created_date = d.snapshot_date                            as is_created_on_date

from open_days d
join opportunities o on o.opportunity_id = d.opportunity_id
