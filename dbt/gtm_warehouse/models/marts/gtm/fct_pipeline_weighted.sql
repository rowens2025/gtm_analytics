-- Grain: one row per open opportunity.
--
-- Bottoms-up expected value of what is already in the pipeline. Each open deal
-- is multiplied by the historical probability of eventually winning *from the
-- stage it is sitting in*, for its contract type and foothold state — not by a
-- rep-entered percentage, and not by the one-step transition rate.
--
-- Expected close month is derived rather than taken from the CRM, because open
-- deals in this dataset carry no CloseDate (which is realistic — a projected
-- close date is a rep's opinion, and half of them are blank anyway). The
-- estimate is the segment's average cycle less the days already elapsed,
-- floored at the current month: a deal that is already past its typical cycle is
-- expected now, not in the past.

with open_opportunities as (

    select * from {{ ref('int_opportunity_enriched') }}
    where is_open

),

stage_probabilities as (

    select
        contract_type,
        has_foothold,
        stage_from,
        p_win_from_stage,
        sample_size,
        is_reliable
    from {{ ref('fct_stage_conversion') }}

),

-- Fallbacks for cells with too little history to stand alone.
stage_fallback_contract as (

    select
        contract_type,
        stage_from,
        sum(won_count)::numeric / nullif(sum(closed_count), 0) as p_win
    from {{ ref('fct_stage_conversion') }}
    group by contract_type, stage_from

),

stage_fallback_global as (

    select
        stage_from,
        sum(won_count)::numeric / nullif(sum(closed_count), 0) as p_win
    from {{ ref('fct_stage_conversion') }}
    group by stage_from

),

segment_cycle as (

    select
        contract_type,
        has_foothold,
        avg_cycle_days
    from {{ ref('fct_segment_funnel') }}

),

resolved as (

    select
        o.*,
        coalesce(
            case when sp.is_reliable then sp.p_win_from_stage end,
            sfc.p_win,
            sfg.p_win,
            0.10
        )                                                       as p_win,
        case
            when sp.is_reliable   then 'cell'
            when sfc.p_win is not null then 'contract_type'
            when sfg.p_win is not null then 'global'
            else 'default'
        end                                                     as probability_source,
        coalesce(sc.avg_cycle_days, 180)                        as expected_cycle_days
    from open_opportunities o
    left join stage_probabilities sp
           on sp.contract_type = o.contract_type
          and sp.has_foothold  = o.has_foothold
          and sp.stage_from    = o.stage_name
    left join stage_fallback_contract sfc
           on sfc.contract_type = o.contract_type
          and sfc.stage_from    = o.stage_name
    left join stage_fallback_global sfg
           on sfg.stage_from = o.stage_name
    left join segment_cycle sc
           on sc.contract_type = o.contract_type
          and sc.has_foothold  = o.has_foothold

)

select
    opportunity_id                                              as opportunity_key,
    opportunity_id,
    account_id                                                  as account_key,
    account_name,
    rep_id                                                      as rep_key,
    rep_name,
    team,

    contract_type,
    segment,
    region,
    funding_source,
    has_foothold,
    foothold_strength,
    procurement_type,
    lead_source,

    stage_name                                                  as current_stage,
    created_date,
    days_open,

    amount,
    round(p_win::numeric, 4)                                    as p_win,
    round((amount * p_win)::numeric, 2)                         as expected_acv,
    probability_source,
    expected_cycle_days,

    -- Land the deal on a month: remaining cycle from today, never in the past.
    greatest(
        date_trunc('month', {{ analysis_end_date() }})::date,
        date_trunc('month',
            {{ analysis_end_date() }}
            + (greatest(expected_cycle_days - days_open, 0))::int
        )::date
    )                                                           as expected_close_month,

    days_open > expected_cycle_days                             as is_past_expected_cycle

from resolved
