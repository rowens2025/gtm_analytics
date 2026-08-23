-- When each agency was a live, paying customer.
--
-- Derived from the billing line items rather than the subscription header,
-- because an account can hold overlapping subscriptions (a reactivated agency
-- has two) and what matters is whether *any* revenue was live on a given date.
-- This is the input to the time-aware foothold count — a neighbour only counts
-- as a foothold if it was already live at the moment the lead appeared.

with line_items as (

    select * from {{ ref('stg_billing__subscription_line_items') }}

),

per_account as (

    select
        account_id,
        min(effective_date)                                          as first_live_date,
        case when bool_or(end_date is null) then null
             else max(end_date) end                                  as last_live_date
    from line_items
    group by account_id

)

select
    account_id,
    first_live_date,
    last_live_date,
    coalesce(last_live_date, date '9999-12-31')                      as live_through,
    last_live_date is null                                           as is_active_customer
from per_account
