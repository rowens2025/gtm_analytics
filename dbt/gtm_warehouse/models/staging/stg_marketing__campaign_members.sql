-- Deduped on member_id: campaign exports repeat rows when a sync is retried.
with source as (

    select * from {{ source('raw_marketing', 'campaign_members') }}

),

deduped as (

    select *,
        row_number() over (partition by member_id order by _loaded_at) as _row
    from source

)

select
    {{ clean_text('member_id') }}       as member_id,
    {{ clean_text('campaign_id') }}     as campaign_id,
    {{ clean_text('lead_id') }}         as lead_id,
    {{ parse_timestamp('joined_at') }}  as joined_at,
    {{ clean_text('touch_type') }}      as touch_type

from deduped
where _row = 1
  and {{ clean_text('member_id') }} is not null
