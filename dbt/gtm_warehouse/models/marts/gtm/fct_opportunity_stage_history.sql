-- Grain: opportunity x stage occupied.
--
-- Stage velocity and the stall report. `is_stuck` compares a deal's time in its
-- current stage against the segment's own typical dwell for that stage — a
-- military deal sitting 90 days in Legal/Procurement is normal, a municipal one
-- is not, so a single global threshold would flag the wrong deals.

with history as (

    select * from {{ ref('int_opportunity_stage_history') }}

),

opportunities as (

    select * from {{ ref('int_opportunity_enriched') }}

),

joined as (

    select
        h.stage_history_key,
        h.opportunity_id,
        h.stage_name,
        h.stage_sequence,
        h.stage_order,
        h.entered_at,
        h.exited_at,
        h.days_in_stage,
        h.is_terminal_stage,
        h.is_current_stage,

        o.account_id,
        o.account_name,
        o.rep_id,
        o.rep_name,
        o.team,
        o.contract_type,
        o.segment,
        o.region,
        o.funding_source,
        o.has_foothold,
        o.amount,
        o.opportunity_type,
        o.procurement_type,
        o.is_won,
        o.is_closed,
        o.is_open
    from history h
    join opportunities o using (opportunity_id)

),

-- What "normal" looks like for this stage in this segment, measured on closed
-- deals only (open deals still accruing time would inflate the benchmark).
benchmarks as (

    select
        contract_type,
        stage_name,
        avg(days_in_stage)                                          as segment_avg_days,
        percentile_cont(0.5) within group (order by days_in_stage)  as segment_median_days
    from joined
    where is_closed
      and not is_terminal_stage
    group by contract_type, stage_name

)

select
    j.*,
    round(b.segment_avg_days::numeric, 1)                           as segment_avg_days_in_stage,
    round(b.segment_median_days::numeric, 1)                        as segment_median_days_in_stage,

    -- The stuck flag the MCP drill_records tool reads.
    (j.is_current_stage
     and b.segment_avg_days is not null
     and j.days_in_stage > b.segment_avg_days * 1.5)                as is_stuck,

    round((j.days_in_stage / nullif(b.segment_avg_days, 0))::numeric, 2) as dwell_vs_segment_avg

from joined j
left join benchmarks b
       on b.contract_type = j.contract_type
      and b.stage_name    = j.stage_name
