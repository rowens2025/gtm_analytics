with source as (

    select * from {{ source('raw_marketing', 'ad_spend_daily') }}

)

select
    {{ parse_date('spend_date') }}      as spend_date,
    {{ clean_text('channel') }}         as channel,
    {{ parse_money('spend') }}          as spend,
    {{ clean_text('impressions') }}::bigint as impressions,
    {{ clean_text('clicks') }}::bigint      as clicks

from source
