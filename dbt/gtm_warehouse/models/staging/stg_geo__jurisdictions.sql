with source as (

    select * from {{ source('raw_geo', 'jurisdiction') }}

)

select
    {{ clean_text('jurisdiction_id') }}     as jurisdiction_id,
    btrim(name)                             as jurisdiction_name,
    {{ normalize_label('region') }}         as region,
    upper({{ clean_text('state_code') }})   as state_code

from source
where {{ clean_text('jurisdiction_id') }} is not null
