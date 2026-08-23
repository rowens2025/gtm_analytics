-- Grain: contract type x foothold.
--
-- The segment base rates the forecast engine loads as its defaults, and the
-- table that makes the foothold uplift a measured fact rather than an assertion.
--
-- Small-sample handling, as promised: where a (contract type x foothold) cell is
-- too thin to trust, `fallback_used` says so and the reported rate falls back to
-- the contract type's blended rate, then to the global rate. sample_size is on
-- every row either way — a 22% win rate on 9 deals should never be presented
-- with the same confidence as 22% on 900.

with funnel as (

    select * from {{ ref('int_funnel_events') }}

),

opportunities as (

    select * from {{ ref('int_opportunity_enriched') }}

),

-- Lead-level funnel steps, attributed to the segment and to the foothold state
-- of the opportunity the lead became (leads that never converted inherit their
-- agency's segment and are counted as not-footholded, which is the truth: no
-- opportunity ever existed to be helped by a neighbour).
lead_base as (

    select
        f.contract_type,
        coalesce(f.has_foothold, false)                     as has_foothold,
        f.reached_mql,
        f.reached_sql,
        f.reached_opportunity,
        f.reached_won,
        f.opportunity_amount,
        f.days_opportunity_to_close,
        coalesce(f.is_matured, f.lead_created_at::date <= {{ analysis_end_date() }} - 270) as is_matured
    from funnel f
    where f.contract_type is not null

),

cell as (

    select
        contract_type,
        has_foothold,
        count(*)                                                as leads,
        count(*) filter (where reached_mql)                     as mqls,
        count(*) filter (where reached_sql)                     as sqls,
        count(*) filter (where reached_opportunity)             as opportunities,
        count(*) filter (where reached_won)                     as wins,
        avg(opportunity_amount) filter (where reached_won)      as avg_acv,
        avg(days_opportunity_to_close) filter (where reached_won) as avg_cycle_days
    from lead_base
    where is_matured
    group by contract_type, has_foothold

),

-- Opportunity-level win rate, on the strict conversion population. Kept separate
-- from the lead funnel because the denominators differ: this one is "of deals
-- that reached a decision", not "of leads that arrived".
opp_cell as (

    select
        contract_type,
        has_foothold,
        count(*) filter (where is_closed)                       as closed_opportunities,
        count(*) filter (where is_won)                          as won_opportunities,
        avg(sales_cycle_days) filter (where is_won)             as avg_won_cycle_days,
        avg(amount) filter (where is_won)                       as avg_won_acv
    from opportunities
    where is_conversion_measurable
    group by contract_type, has_foothold

),

-- Fallbacks for thin cells.
by_contract_type as (

    select
        contract_type,
        sum(closed_opportunities)                               as closed_opportunities,
        sum(won_opportunities)                                  as won_opportunities
    from opp_cell
    group by contract_type

),

global as (

    select
        sum(closed_opportunities)                               as closed_opportunities,
        sum(won_opportunities)                                  as won_opportunities
    from opp_cell

),

joined as (

    select
        c.contract_type,
        c.has_foothold,
        c.leads,
        c.mqls,
        c.sqls,
        c.opportunities,
        c.wins,
        c.avg_acv,
        c.avg_cycle_days,
        o.closed_opportunities,
        o.won_opportunities,
        o.avg_won_cycle_days,
        o.avg_won_acv,
        bct.won_opportunities::numeric / nullif(bct.closed_opportunities, 0)  as contract_type_win_rate,
        g.won_opportunities::numeric   / nullif(g.closed_opportunities, 0)    as global_win_rate
    from cell c
    left join opp_cell o
           on o.contract_type = c.contract_type
          and o.has_foothold  = c.has_foothold
    left join by_contract_type bct on bct.contract_type = c.contract_type
    cross join global g

)

select
    {{ dbt_utils.generate_surrogate_key(['contract_type', 'has_foothold']) }} as segment_funnel_key,
    contract_type,
    has_foothold,

    leads,
    mqls,
    sqls,
    opportunities,
    wins,
    closed_opportunities,
    won_opportunities,

    round((mqls::numeric          / nullif(leads, 0)),          4)  as lead_to_mql,
    round((sqls::numeric          / nullif(mqls, 0)),           4)  as mql_to_sql,
    round((opportunities::numeric / nullif(sqls, 0)),           4)  as sql_to_opportunity,
    round((wins::numeric          / nullif(opportunities, 0)),  4)  as opportunity_to_won,
    round((wins::numeric          / nullif(leads, 0)),          4)  as lead_to_won,

    -- The headline. Falls back when the cell is too thin to stand on its own.
    round(coalesce(
        case when closed_opportunities >= 30
             then won_opportunities::numeric / nullif(closed_opportunities, 0) end,
        contract_type_win_rate,
        global_win_rate
    )::numeric, 4)                                                  as win_rate,

    case
        when closed_opportunities >= 30 then 'none'
        when contract_type_win_rate is not null then 'contract_type'
        else 'global'
    end                                                             as fallback_used,

    round(avg_won_acv::numeric, 0)                                  as avg_acv,
    round(coalesce(avg_won_cycle_days, avg_cycle_days)::numeric, 1) as avg_cycle_days,

    closed_opportunities                                            as sample_size,
    closed_opportunities >= 30                                      as is_reliable

from joined
