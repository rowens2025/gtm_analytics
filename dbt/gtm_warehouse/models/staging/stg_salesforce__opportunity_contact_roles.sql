with source as (

    select * from {{ source('raw_salesforce', 'opportunity_contact_role') }}

)

select
    {{ clean_text('"Id"') }}                as contact_role_id,
    {{ clean_text('"OpportunityId"') }}     as opportunity_id,
    {{ clean_text('"ContactId"') }}         as contact_id,
    {{ normalize_label('"Role"') }}         as contact_role,
    {{ parse_bool('"IsPrimary"') }}         as is_primary

from source
where {{ clean_text('"Id"') }} is not null
