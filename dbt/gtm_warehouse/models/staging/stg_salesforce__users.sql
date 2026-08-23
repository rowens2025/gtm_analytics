with source as (

    select * from {{ source('raw_salesforce', 'user') }}

)

select
    {{ clean_text('"Id"') }}            as rep_id,
    btrim("Name")                       as rep_name,
    {{ clean_text('"Team"') }}          as team,
    {{ normalize_label('"Region"') }}   as region,
    {{ parse_bool('"IsActive"') }}      as is_active,
    {{ parse_timestamp('"CreatedDate"') }} as created_at

from source
where {{ clean_text('"Id"') }} is not null
