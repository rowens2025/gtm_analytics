-- Module catalogue, with how much ARR each module currently carries. Add-ons are
-- the expansion vehicle in this motion, so "which module drives expansion" needs
-- to be answerable straight off the dimension.

with products as (

    select * from {{ ref('stg_billing__products') }}

),

current_month as (

    select max(month_start) as month_start
    from {{ ref('int_account_arr_monthly') }}

),

live_lines as (

    select
        li.product_code,
        count(distinct li.account_id)                       as accounts_live,
        sum(li.annual_amount)                               as current_arr,
        sum(li.seats)                                       as current_seats
    from {{ ref('stg_billing__subscription_line_items') }} li
    cross join current_month cm
    where li.effective_date <= cm.month_start
      and (li.end_date is null or li.end_date > cm.month_start)
    group by li.product_code

),

adoption as (

    select
        product_code,
        count(*) filter (where change_reason = 'Module Added')   as times_added,
        count(*) filter (where change_reason = 'Seat Increase')  as times_upsized,
        count(*) filter (where change_reason = 'Seat Reduction') as times_downsized
    from {{ ref('stg_billing__subscription_line_items') }}
    group by product_code

)

select
    p.product_code                                          as product_key,
    p.product_code,
    p.product_name,
    p.list_price_monthly,
    p.list_price_monthly * 12                               as list_price_annual,
    p.is_addon,
    case when p.is_addon then 'Add-on' else 'Core' end      as product_tier,

    coalesce(l.accounts_live, 0)                            as accounts_live,
    coalesce(l.current_arr, 0)                              as current_arr,
    coalesce(l.current_seats, 0)                            as current_seats,
    coalesce(a.times_added, 0)                              as times_added,
    coalesce(a.times_upsized, 0)                            as times_upsized,
    coalesce(a.times_downsized, 0)                          as times_downsized

from products p
left join live_lines l on l.product_code = p.product_code
left join adoption a   on a.product_code = p.product_code
