with source as (

    select * from {{ source('raw_salesforce', 'contact') }}

)

select
    {{ clean_text('"Id"') }}            as contact_id,
    {{ clean_text('"AccountId"') }}     as account_id,
    btrim("Name")                       as contact_name,
    {{ clean_text('"Title"') }}         as job_title,
    lower({{ clean_text('"Email"') }})  as email,
    {{ clean_text('"Phone"') }}         as phone,
    {{ parse_timestamp('"CreatedDate"') }} as created_at

from source
where {{ clean_text('"Id"') }} is not null
