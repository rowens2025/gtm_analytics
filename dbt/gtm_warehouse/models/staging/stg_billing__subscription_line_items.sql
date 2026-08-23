-- Product-level, effective-dated subscription rows. A seat change ends one row
-- and opens another, which is what makes ARR at any past month reconstructable
-- without a snapshot. Amounts sometimes arrive currency-formatted.
with source as (

    select * from {{ source('raw_billing', 'subscription_line_items') }}

),

deduped as (

    select *,
        row_number() over (partition by line_id order by _loaded_at) as _row
    from source

)

select
    {{ clean_text('line_id') }}             as line_id,
    {{ clean_text('subscription_id') }}     as subscription_id,
    {{ clean_text('account_id') }}          as account_id,
    {{ clean_text('product_code') }}        as product_code,
    {{ clean_text('seats') }}::int          as seats,
    {{ parse_money('monthly_amount') }}     as monthly_amount,
    {{ parse_money('monthly_amount') }} * 12 as annual_amount,
    {{ parse_date('effective_date') }}      as effective_date,
    {{ parse_date('end_date') }}            as end_date,
    {{ clean_text('change_reason') }}       as change_reason

from deduped
where _row = 1
  and {{ clean_text('line_id') }} is not null
