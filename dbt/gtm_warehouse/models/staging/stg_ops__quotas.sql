with source as (

    select * from {{ source('raw_ops', 'quotas') }}

)

select
    {{ clean_text('quota_id') }}        as quota_id,
    {{ clean_text('rep_id') }}          as rep_id,
    {{ clean_text('fiscal_period') }}   as fiscal_period,
    {{ parse_date('period_start') }}    as period_start,
    {{ parse_date('period_end') }}      as period_end,
    {{ parse_money('quota_amount') }}   as quota_amount

from source
where {{ clean_text('quota_id') }} is not null
