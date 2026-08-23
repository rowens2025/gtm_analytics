with source as (

    select * from {{ source('raw_product', 'usage_events') }}

),

deduped as (

    select *,
        row_number() over (partition by event_id order by _loaded_at) as _row
    from source

)

select
    {{ clean_text('event_id') }}        as event_id,
    {{ clean_text('account_id') }}      as account_id,
    {{ clean_text('user_id') }}         as product_user_id,
    {{ clean_text('feature') }}         as feature,
    {{ parse_timestamp('event_ts') }}   as event_at,
    {{ clean_text('session_id') }}      as session_id

from deduped
where _row = 1
  and {{ clean_text('event_id') }} is not null
