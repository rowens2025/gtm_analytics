with source as (

    select * from {{ source('raw_marketing', 'campaigns') }}

)

select
    {{ clean_text('campaign_id') }}         as campaign_id,
    btrim(campaign_name)                    as campaign_name,
    {{ clean_text('channel') }}             as channel,
    {{ parse_money('spend') }}              as spend,
    {{ parse_date('start_date') }}          as start_date,
    {{ parse_date('end_date') }}            as end_date,
    {{ clean_text('target_segment') }}      as target_segment

from source
where {{ clean_text('campaign_id') }} is not null
