-- Agencies, current state. Casing drift and stray whitespace are normalised here
-- so every downstream model can group by contract_type without a CASE statement.
with source as (

    select * from {{ source('raw_salesforce', 'account') }}

)

select
    {{ clean_text('"Id"') }}                        as account_id,
    btrim("Name")                                   as account_name,
    {{ normalize_label('"Type"') }}                 as account_type,
    {{ clean_text('"BillingState"') }}              as billing_state,
    {{ normalize_label('"Region__c"') }}            as region,
    {{ normalize_label('"Segment__c"') }}           as segment,
    {{ normalize_label('"Contract_Type__c"') }}     as contract_type,
    {{ clean_text('"Jurisdiction_Id__c"') }}        as jurisdiction_id,
    {{ normalize_label('"Funding_Source__c"') }}    as funding_source,
    {{ normalize_label('"Tier__c"') }}              as tier,
    {{ clean_text('"Parent_Region_Id"') }}          as parent_region_id,
    {{ parse_timestamp('"CreatedDate"') }}          as created_at

from source
where {{ clean_text('"Id"') }} is not null
