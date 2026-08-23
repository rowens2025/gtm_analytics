with source as (

    select * from {{ source('raw_billing', 'subscriptions') }}

)

select
    {{ clean_text('subscription_id') }}     as subscription_id,
    {{ clean_text('account_id') }}          as account_id,
    {{ parse_date('start_date') }}          as start_date,
    {{ parse_date('end_date') }}            as end_date,
    {{ normalize_label('status') }}         as status,
    {{ normalize_label('billing_frequency') }} as billing_frequency,
    {{ parse_bool('auto_renew') }}          as auto_renew

from source
where {{ clean_text('subscription_id') }} is not null
