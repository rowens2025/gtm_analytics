-- Deals. Two pieces of real mess handled here:
--   * Amount arrives as "$112,000.00" for some rows and as 0 / -15000 / '' for a
--     handful of broken ones. Junk amounts are nulled rather than dropped —
--     deleting the row would quietly distort win rate.
--   * CloseDate is exported in four different date formats, and is null while a
--     deal is still open.
with source as (

    select * from {{ source('raw_salesforce', 'opportunity') }}

),

parsed as (

    select
        {{ clean_text('"Id"') }}                        as opportunity_id,
        {{ clean_text('"AccountId"') }}                 as account_id,
        {{ clean_text('"OwnerId"') }}                   as owner_id,
        btrim("Name")                                   as opportunity_name,
        {{ normalize_stage('"StageName"') }}            as stage_name,
        {{ parse_money('"Amount"') }}                   as amount_raw,
        {{ clean_text('"Product_Modules__c"') }}        as product_modules,
        {{ normalize_label('"Type"') }}                 as opportunity_type,
        {{ normalize_label('"LeadSource"') }}           as lead_source,
        {{ clean_text('"Procurement_Type__c"') }}       as procurement_type,
        {{ parse_timestamp('"CreatedDate"') }}          as created_at,
        {{ parse_date('"CloseDate"') }}                 as close_date,
        {{ parse_bool('"IsWon"') }}                     as is_won,
        {{ parse_bool('"IsClosed"') }}                  as is_closed,
        {{ clean_text('"Fiscal_Year__c"') }}            as fiscal_year
    from source
    where {{ clean_text('"Id"') }} is not null

)

select
    opportunity_id,
    account_id,
    owner_id,
    opportunity_name,
    stage_name,
    case when amount_raw > 0 then amount_raw end as amount,
    amount_raw is not null and amount_raw <= 0    as has_invalid_amount,
    product_modules,
    opportunity_type,
    lead_source,
    procurement_type,
    created_at,
    close_date,
    coalesce(is_won, false)                       as is_won,
    coalesce(is_closed, false)                    as is_closed,
    fiscal_year
from parsed
