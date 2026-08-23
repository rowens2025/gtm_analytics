with source as (

    select * from {{ source('raw_billing', 'products') }}

)

select
    {{ clean_text('product_code') }}    as product_code,
    btrim(product_name)                 as product_name,
    {{ parse_money('list_price') }}     as list_price_monthly,
    {{ parse_bool('is_addon') }}        as is_addon

from source
where {{ clean_text('product_code') }} is not null
