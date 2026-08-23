-- Grain: contract type (with the foothold split resolved into columns).
--
-- Turns the geographic network effect into two numbers a human can argue with:
--
--   foothold_uplift          p(win | foothold) / p(win | no foothold)
--   pct_leads_with_foothold  how much of the funnel even has the advantage
--
-- Both are **measured from the modelled data**. Nothing downstream hard-codes an
-- uplift; if the effect were not in the data this table would report ~1.0x and
-- the forecast lever would correctly do nothing.
--
-- Deal-level foothold detail (neighbour_customer_count, foothold_strength) lives
-- on fct_opportunities — this table is the aggregate read.

with opportunities as (

    select * from {{ ref('int_opportunity_enriched') }}
    where is_conversion_measurable

),

by_cell as (

    select
        contract_type,
        has_foothold,
        count(*) filter (where is_closed)                        as closed_opportunities,
        count(*) filter (where is_won)                           as won_opportunities,
        count(*)                                                 as opportunities,
        avg(neighbour_customer_count)                            as avg_neighbour_customers,
        avg(amount) filter (where is_won)                        as avg_won_acv,
        avg(sales_cycle_days) filter (where is_won)              as avg_won_cycle_days
    from opportunities
    group by contract_type, has_foothold

),

pivoted as (

    select
        contract_type,

        sum(opportunities)                                                          as total_opportunities,
        sum(opportunities) filter (where has_foothold)                              as footholded_opportunities,
        sum(closed_opportunities) filter (where has_foothold)                       as footholded_closed,
        sum(won_opportunities)    filter (where has_foothold)                       as footholded_won,
        sum(closed_opportunities) filter (where not has_foothold)                   as unfootholded_closed,
        sum(won_opportunities)    filter (where not has_foothold)                   as unfootholded_won,

        avg(avg_neighbour_customers) filter (where has_foothold)                    as avg_neighbour_customers,
        avg(avg_won_acv)        filter (where has_foothold)                         as footholded_avg_acv,
        avg(avg_won_acv)        filter (where not has_foothold)                     as unfootholded_avg_acv,
        avg(avg_won_cycle_days) filter (where has_foothold)                         as footholded_cycle_days,
        avg(avg_won_cycle_days) filter (where not has_foothold)                     as unfootholded_cycle_days
    from by_cell
    group by contract_type

),

rates as (

    select
        *,
        footholded_won::numeric   / nullif(footholded_closed, 0)    as win_rate_with_foothold,
        unfootholded_won::numeric / nullif(unfootholded_closed, 0)  as win_rate_without_foothold
    from pivoted

)

select
    contract_type                                               as foothold_key,
    contract_type,

    total_opportunities,
    footholded_opportunities,
    footholded_closed,
    footholded_won,
    unfootholded_closed,
    unfootholded_won,

    round((footholded_opportunities::numeric
           / nullif(total_opportunities, 0)), 4)                as pct_leads_with_foothold,

    round(win_rate_with_foothold::numeric, 4)                   as win_rate_with_foothold,
    round(win_rate_without_foothold::numeric, 4)                as win_rate_without_foothold,
    round((win_rate_with_foothold
           / nullif(win_rate_without_foothold, 0))::numeric, 3) as foothold_uplift,

    round(avg_neighbour_customers::numeric, 2)                  as avg_neighbour_customers,
    round(footholded_avg_acv::numeric, 0)                       as footholded_avg_acv,
    round(unfootholded_avg_acv::numeric, 0)                     as unfootholded_avg_acv,
    round(footholded_cycle_days::numeric, 1)                    as footholded_cycle_days,
    round(unfootholded_cycle_days::numeric, 1)                  as unfootholded_cycle_days,

    least(footholded_closed, unfootholded_closed)               as sample_size,
    least(footholded_closed, unfootholded_closed) >= 30         as is_reliable

from rates
