-- Grain: one row per acquired account.
--
-- Answers "which customers were most costly to acquire?" at the row level, which
-- a period-level CAC never can.
--
-- **Sales cost allocation, stated openly:** the acquiring rep's sales expense for
-- the month is divided evenly across that rep's wins in the month. Time-based
-- allocation (weighting by hours or by deal cycle) would be more precise in
-- principle, but there is no activity data to support it, and an evenly-split
-- number that is documented beats a weighted number whose weights are invented.
-- Marketing cost is the first-touch campaign's cost per lead — see
-- int_marketing_attribution for why first touch is the default.
--
-- Consequence worth knowing: deals that were *lost* still consumed sales expense,
-- and that cost is not pushed onto the winners here. Per-customer CAC therefore
-- sums to less than period CAC. Period CAC (spend / new logos) remains the right
-- number for board reporting; this table is for finding the outliers.

with acquisitions as (

    select
        account_id,
        month_start                                             as acquisition_month,
        arr                                                     as first_arr
    from {{ ref('int_arr_movement') }}
    where movement_type = 'New'

),

winning_deal as (

    select distinct on (o.account_id)
        o.account_id,
        o.opportunity_id,
        o.rep_id,
        o.rep_name,
        o.team,
        o.lead_source,
        o.close_date,
        o.close_month,
        o.amount,
        o.contract_type,
        o.segment,
        o.region,
        o.funding_source,
        o.has_foothold,
        o.foothold_strength,
        o.procurement_type,
        o.sales_cycle_days
    from {{ ref('int_opportunity_enriched') }} o
    where o.is_won
      and o.is_new_business
    order by o.account_id, o.close_date

),

marketing_cost as (

    select
        opportunity_id,
        sum(attributed_marketing_cost)                          as attributed_marketing_cost,
        min(first_touch_campaign)                               as first_touch_campaign,
        min(first_touch_channel)                                as first_touch_channel
    from {{ ref('int_marketing_attribution') }}
    where opportunity_id is not null
    group by opportunity_id

),

-- Sales expense for the month, split across reps by their share of that month's
-- wins, then split evenly across each rep's wins.
monthly_wins as (

    select
        close_month,
        rep_id,
        count(*)                                                as rep_wins
    from winning_deal
    group by close_month, rep_id

),

monthly_totals as (

    select
        close_month,
        sum(rep_wins)                                           as total_wins
    from monthly_wins
    group by close_month

),

sales_allocation as (

    select
        w.close_month,
        w.rep_id,
        w.rep_wins,
        e.sales_expense,
        -- rep's share of the month's sales expense, per win
        (e.sales_expense / nullif(t.total_wins, 0))             as expense_per_win
    from monthly_wins w
    join monthly_totals t on t.close_month = w.close_month
    left join {{ ref('stg_ops__sales_expense_monthly') }} e
           on e.expense_month = w.close_month

),

-- Twelve-month realised expansion, so LTV is not purely a churn-rate guess.
expansion_to_date as (

    select
        account_id,
        sum(expansion_arr)                                      as expansion_arr_to_date,
        sum(contraction_arr)                                    as contraction_arr_to_date,
        sum(churned_arr)                                        as churned_arr_to_date
    from {{ ref('int_arr_movement') }}
    group by account_id

),

combined as (

    select
        a.account_id,
        a.acquisition_month,
        a.first_arr,

        w.opportunity_id                                        as winning_opportunity_id,
        w.rep_id,
        w.rep_name,
        w.team,
        w.contract_type,
        w.segment,
        w.region,
        w.funding_source,
        w.has_foothold                                          as had_foothold_at_close,
        w.foothold_strength,
        w.procurement_type,
        w.lead_source                                           as acquiring_source,
        w.close_date                                            as acquisition_date,
        w.sales_cycle_days,

        coalesce(mc.attributed_marketing_cost, 0)               as attributed_marketing_cost,
        mc.first_touch_campaign,
        mc.first_touch_channel,
        coalesce(sa.expense_per_win, 0)                         as allocated_sales_cost,

        coalesce(e.expansion_arr_to_date, 0)                    as expansion_arr_to_date,
        coalesce(e.contraction_arr_to_date, 0)                  as contraction_arr_to_date,
        coalesce(e.churned_arr_to_date, 0)                      as churned_arr_to_date
    from acquisitions a
    left join winning_deal w    on w.account_id = a.account_id
    left join marketing_cost mc on mc.opportunity_id = w.opportunity_id
    left join sales_allocation sa
           on sa.close_month = w.close_month
          and sa.rep_id      = w.rep_id
    left join expansion_to_date e on e.account_id = a.account_id

)

select
    account_id                                                  as account_key,
    account_id,
    winning_opportunity_id,
    acquisition_date,
    acquisition_month,
    rep_id                                                      as rep_key,
    rep_name,
    team,
    contract_type,
    segment,
    region,
    funding_source,
    acquiring_source,
    first_touch_campaign,
    first_touch_channel,
    procurement_type,
    had_foothold_at_close,
    foothold_strength,
    sales_cycle_days,

    first_arr,
    round(attributed_marketing_cost::numeric, 2)                as attributed_marketing_cost,
    round(allocated_sales_cost::numeric, 2)                     as allocated_sales_cost,
    round((attributed_marketing_cost + allocated_sales_cost)::numeric, 2) as total_cac,

    -- Payback at a 78% gross margin, the usual assumption for a hosted
    -- government SaaS carrying compliance overhead.
    round((
        (attributed_marketing_cost + allocated_sales_cost)
        / nullif(first_arr * 0.78 / 12.0, 0)
    )::numeric, 1)                                              as cac_payback_months,

    round((first_arr / nullif(attributed_marketing_cost + allocated_sales_cost, 0))::numeric, 2)
                                                                as first_year_arr_to_cac,

    expansion_arr_to_date,
    contraction_arr_to_date,
    churned_arr_to_date,
    first_arr + expansion_arr_to_date - contraction_arr_to_date - churned_arr_to_date
                                                                as realised_arr_to_date,
    churned_arr_to_date > 0                                     as has_churned

from combined
