-- The account CDC feed, cleaned but still shaped as change events. Turning it
-- into Type-2 history is int_account_scd's job, not staging's.
with source as (

    select * from {{ source('raw_salesforce', 'account_change_log') }}

)

select
    {{ clean_text('change_id') }}       as change_id,
    {{ clean_text('account_id') }}      as account_id,
    {{ clean_text('field_name') }}      as field_name,
    {{ normalize_label('old_value') }}  as old_value,
    {{ normalize_label('new_value') }}  as new_value,
    {{ parse_date('effective_date') }}  as effective_date

from source
where {{ clean_text('change_id') }} is not null
