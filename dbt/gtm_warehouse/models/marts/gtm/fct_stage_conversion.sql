-- Grain: contract type x foothold x stage transition.
--
-- The base-rate table the forecast engine reads for its defaults, and the model
-- behind "where do deals stall?".
--
-- Two different probabilities live here and they are easy to confuse:
--
--   transition_probability  of the deals that reached this stage, what share
--                           moved to the *next* one
--   p_win_from_stage        of the deals that reached this stage, what share
--                           eventually closed won
--
-- The first is a one-step rate; the second is the cumulative rate a weighted
-- pipeline needs. A deal sitting in Pilot is not 65% likely to be won because
-- 65% of Pilot deals advance — it is likely to be won at the compounded rate of
-- every remaining step, which is what p_win_from_stage measures directly.
--
-- Population: matured, lead-attributable new-business deals only. sample_size is
-- carried on every row so a thin cell can be spotted rather than trusted, and
-- `is_reliable` marks the cells with enough observations to stand alone.

{% set ladder = ['Prospecting', 'Qualification', 'RFP/Proposal', 'Pilot', 'Legal/Procurement'] %}

with stage_history as (

    select * from {{ ref('int_opportunity_stage_history') }}

),

opportunities as (

    select * from {{ ref('int_opportunity_enriched') }}
    where is_conversion_measurable

),

-- One row per (deal, stage it ever occupied).
reached as (

    select distinct
        h.opportunity_id,
        h.stage_name,
        h.stage_order,
        o.contract_type,
        o.has_foothold,
        o.is_won,
        o.is_closed
    from stage_history h
    join opportunities o using (opportunity_id)
    where h.stage_name in ({{ "'" ~ ladder | join("', '") ~ "'" }})

),

-- Did each deal go on to reach the following stage?
advanced as (

    select
        r.opportunity_id,
        r.stage_name,
        r.stage_order,
        r.contract_type,
        r.has_foothold,
        r.is_won,
        r.is_closed,
        exists (
            select 1
            from stage_history n
            where n.opportunity_id = r.opportunity_id
              and n.stage_order    = r.stage_order + 1
        )                                                   as advanced_to_next
    from reached r

),

dwell as (

    select
        h.opportunity_id,
        h.stage_name,
        h.days_in_stage
    from stage_history h
    where not h.is_terminal_stage

),

aggregated as (

    select
        a.contract_type,
        a.has_foothold,
        a.stage_name                                        as stage_from,
        a.stage_order,
        count(*)                                            as reached_count,
        count(*) filter (where a.advanced_to_next)          as advanced_count,
        count(*) filter (where a.is_won)                    as won_count,
        count(*) filter (where a.is_closed)                 as closed_count,
        avg(d.days_in_stage)                                as avg_days_in_stage,
        percentile_cont(0.5) within group (order by d.days_in_stage) as median_days_in_stage
    from advanced a
    left join dwell d
           on d.opportunity_id = a.opportunity_id
          and d.stage_name     = a.stage_name
    group by a.contract_type, a.has_foothold, a.stage_name, a.stage_order

)

select
    {{ dbt_utils.generate_surrogate_key(['contract_type', 'has_foothold', 'stage_from']) }} as stage_conversion_key,
    contract_type,
    has_foothold,
    stage_from,
    stage_order,
    case stage_order
        when 1 then 'Qualification'
        when 2 then 'RFP/Proposal'
        when 3 then 'Pilot'
        when 4 then 'Legal/Procurement'
        when 5 then 'Closed Won'
    end                                                     as stage_to,

    reached_count,
    advanced_count,
    won_count,
    closed_count,

    round((advanced_count::numeric / nullif(reached_count, 0)), 4)   as transition_probability,
    -- Cumulative: reached this stage and eventually won. This is what the
    -- weighted pipeline multiplies by.
    round((won_count::numeric / nullif(closed_count, 0)), 4)         as p_win_from_stage,

    round(avg_days_in_stage::numeric, 1)                    as avg_days_in_stage,
    round(median_days_in_stage::numeric, 1)                 as median_days_in_stage,

    reached_count                                           as sample_size,
    reached_count >= 30                                     as is_reliable

from aggregated
