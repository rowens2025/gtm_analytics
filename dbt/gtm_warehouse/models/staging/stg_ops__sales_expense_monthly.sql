with source as (

    select * from {{ source('raw_ops', 'sales_expense_monthly') }}

)

select
    {{ parse_date('expense_month') }}       as expense_month,
    {{ parse_money('sales_expense') }}      as sales_expense,
    {{ parse_money('marketing_expense') }}  as marketing_expense,
    {{ parse_money('sales_expense') }} + {{ parse_money('marketing_expense') }} as total_sm_expense,
    {{ clean_text('headcount') }}::int      as headcount

from source
