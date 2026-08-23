-- Account-month ARR: the core money model.
--
-- Product-level line items are expanded across a monthly spine and summed to one
-- number per agency per month. The join condition is the whole trick:
--
--     effective_date <= month_start  and  (end_date is null or end_date > month_start)
--
-- A seat change ends the old line on the 1st and opens the replacement on the
-- same day. Strict `>` on end_date and `<=` on effective_date means the month of
-- the change picks up the new line and not the old one — get either boundary
-- wrong and every change month either double-counts or drops the account's ARR
-- entirely, which then propagates into a phantom expansion or churn downstream.
--
-- Product detail stops here. From this model on, an account has one ARR number.

with months as (

    select distinct month_start
    from {{ ref('int_date_spine') }}
    where month_start <= date_trunc('month', {{ analysis_end_date() }})::date

),

line_items as (

    select * from {{ ref('stg_billing__subscription_line_items') }}
    where monthly_amount is not null
      and effective_date is not null

),

products as (

    select * from {{ ref('stg_billing__products') }}

),

expanded as (

    select
        m.month_start,
        li.account_id,
        li.product_code,
        p.is_addon,
        sum(li.annual_amount)   as product_arr,
        sum(li.seats)           as seats
    from months m
    join line_items li
      on li.effective_date <= m.month_start
     and (li.end_date is null or li.end_date > m.month_start)
    left join products p on p.product_code = li.product_code
    group by m.month_start, li.account_id, li.product_code, p.is_addon

)

select
    month_start,
    account_id,
    sum(product_arr)                                            as arr,
    sum(product_arr) / 12.0                                     as mrr,
    sum(seats)                                                  as seats,
    count(distinct product_code)                                as module_count,
    count(distinct product_code) filter (where is_addon)        as addon_count,
    bool_or(is_addon)                                           as has_addon,
    sum(product_arr) filter (where not is_addon)                as core_arr,
    sum(product_arr) filter (where is_addon)                    as addon_arr
from expanded
group by month_start, account_id
