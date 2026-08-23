-- Grain: one row per month.
--
-- Total sales and marketing spend, alongside the new customers landed that month
-- and the quarter each belongs to — so period CAC can be computed as a ratio
-- with a proper lag rather than same-period.
--
-- **The lag is the point.** CAC as "this period's spend over this period's new
-- customers" quietly assumes money spent in March produced customers won in
-- March. With a sales cycle of 108 days (Municipal) to 182 days (Military), it
-- did not — it produced customers won in June or September. Same-period CAC
-- therefore reads too cheap while spend is growing and too expensive the moment
-- it is cut, which is exactly backwards from what a board wants to see.
--
-- Both are exposed. `new_customers_same_quarter` supports the naive version so
-- the two can be compared, and the lagged one is the default because it is the
-- one that survives a growth phase.

with expense as (

    select * from {{ ref('stg_ops__sales_expense_monthly') }}

),

acquisitions as (

    select
        acquisition_month,
        contract_type,
        count(*)                as new_customers,
        sum(first_arr)          as new_arr
    from {{ ref('fct_customer_acquisition') }}
    group by acquisition_month, contract_type

),

monthly_acquisitions as (

    select
        acquisition_month,
        sum(new_customers)      as new_customers,
        sum(new_arr)            as new_arr
    from acquisitions
    group by acquisition_month

)

select
    e.expense_month                                             as month_key,
    e.expense_month,
    date_trunc('quarter', e.expense_month)::date                as quarter_start,

    e.sales_expense,
    e.marketing_expense,
    e.total_sm_expense,
    e.headcount,

    coalesce(a.new_customers, 0)                                as new_customers,
    coalesce(a.new_arr, 0)                                      as new_arr,

    -- Same-month CAC. Present so the naive number is available for comparison,
    -- deliberately not the default.
    round(
        (e.total_sm_expense / nullif(a.new_customers, 0))::numeric, 2
    )                                                           as cac_same_period,

    -- Spend three months earlier, which is roughly one sales cycle in this
    -- business. The lagged ratio divides *that* by this month's new customers.
    lag(e.total_sm_expense, 3) over (order by e.expense_month)   as sm_expense_lag_1q,
    round(
        (lag(e.total_sm_expense, 3) over (order by e.expense_month)
         / nullif(a.new_customers, 0))::numeric, 2
    )                                                           as cac_lagged_1q

from expense e
left join monthly_acquisitions a on a.acquisition_month = e.expense_month
