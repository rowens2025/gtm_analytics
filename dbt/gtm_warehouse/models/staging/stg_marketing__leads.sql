-- Inbound leads. created_at is re-rendered as a bare date for ~30% of rows by the
-- exporting system, so it goes through parse_timestamp rather than a plain cast.
with source as (

    select * from {{ source('raw_marketing', 'leads') }}

)

select
    {{ clean_text('lead_id') }}                     as lead_id,
    lower({{ clean_text('email') }})                as email,
    {{ clean_text('first_name') }}                  as first_name,
    {{ clean_text('last_name') }}                   as last_name,
    {{ normalize_label('source') }}                 as lead_source,
    {{ normalize_label('contract_type') }}          as contract_type,
    {{ clean_text('account_id') }}                  as account_id,
    {{ clean_text('jurisdiction_id') }}             as jurisdiction_id,
    {{ parse_timestamp('created_at') }}             as created_at,
    {{ parse_timestamp('mql_at') }}                 as mql_at,
    {{ parse_timestamp('sql_at') }}                 as sql_at,
    {{ clean_text('converted_opportunity_id') }}    as converted_opportunity_id,
    {{ clean_text('status') }}                      as lead_status

from source
where {{ clean_text('lead_id') }} is not null
