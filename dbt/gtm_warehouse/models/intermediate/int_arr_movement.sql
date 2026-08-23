-- The ARR waterfall engine: classify every account-month delta.
--
-- Each account's ARR is compared to its own prior month with LAG() and the
-- change is bucketed:
--
--     New           first month this agency ever had ARR
--     Expansion     existing agency, ARR up
--     Contraction   existing agency, ARR down but still paying
--     Churn         ARR falls to zero
--     Reactivation  ARR returns after a churned month
--
-- The grid is densified from each account's first ARR month to the analysis
-- month, so churn actually produces a row. Without densification an account that
-- stops paying simply stops appearing, and its churn is never recorded — the
-- single most common reason an ARR bridge fails to tie out.
--
-- By construction:
--     New + Expansion + Reactivation - Contraction - Churn = Net New ARR
-- and a singular test (assert_arr_movement_reconciles) proves it against the
-- month-over-month snapshot delta rather than trusting the arithmetic.

with arr as (

    select * from {{ ref('int_account_arr_monthly') }}

),

months as (

    select distinct month_start
    from {{ ref('int_date_spine') }}
    where month_start <= date_trunc('month', {{ analysis_end_date() }})::date

),

bounds as (

    select account_id, min(month_start) as first_arr_month
    from arr
    group by account_id

),

grid as (

    select
        b.account_id,
        m.month_start
    from bounds b
    join months m on m.month_start >= b.first_arr_month

),

densified as (

    select
        g.account_id,
        g.month_start,
        coalesce(a.arr, 0)          as arr,
        coalesce(a.seats, 0)        as seats,
        coalesce(a.module_count, 0) as module_count
    from grid g
    left join arr a
           on a.account_id = g.account_id
          and a.month_start = g.month_start

),

lagged as (

    select
        *,
        lag(arr) over (partition by account_id order by month_start) as prior_arr,
        -- Has this agency ever paid us before this month? Distinguishes a brand
        -- new logo from one coming back.
        coalesce(sum(case when arr > 0 then 1 else 0 end) over (
            partition by account_id
            order by month_start
            rows between unbounded preceding and 1 preceding
        ), 0)                                                       as prior_active_months
    from densified

),

classified as (

    select
        *,
        case
            when prior_arr is null and arr > 0                              then 'New'
            when coalesce(prior_arr, 0) = 0 and arr > 0
                 and prior_active_months > 0                                then 'Reactivation'
            when coalesce(prior_arr, 0) > 0 and arr > prior_arr             then 'Expansion'
            when coalesce(prior_arr, 0) > 0 and arr < prior_arr and arr > 0 then 'Contraction'
            when coalesce(prior_arr, 0) > 0 and arr = 0                     then 'Churn'
            when arr > 0                                                    then 'Flat'
            else 'Inactive'
        end                                                                 as movement_type
    from lagged

)

select
    {{ dbt_utils.generate_surrogate_key(['account_id', 'month_start']) }} as arr_movement_key,
    account_id,
    month_start,
    arr,
    coalesce(prior_arr, 0)                                              as prior_arr,
    seats,
    module_count,
    movement_type,

    case when movement_type = 'New'          then arr              else 0 end as new_arr,
    case when movement_type = 'Reactivation' then arr              else 0 end as reactivation_arr,
    case when movement_type = 'Expansion'    then arr - prior_arr  else 0 end as expansion_arr,
    case when movement_type = 'Contraction'  then prior_arr - arr  else 0 end as contraction_arr,
    case when movement_type = 'Churn'        then prior_arr        else 0 end as churned_arr,

    arr - coalesce(prior_arr, 0)                                        as net_change,

    movement_type = 'Churn'                                             as is_churn_event,
    movement_type in ('New', 'Reactivation')                            as is_acquisition_event,
    arr > 0                                                             as is_active

from classified
