-- Symmetric edge list: every (a, b) also appears as (b, a), so a single join
-- from a jurisdiction finds all of its neighbours.
with source as (

    select * from {{ source('raw_geo', 'jurisdiction_adjacency') }}

)

select distinct
    {{ clean_text('jurisdiction_id') }}          as jurisdiction_id,
    {{ clean_text('neighbor_jurisdiction_id') }} as neighbor_jurisdiction_id

from source
where {{ clean_text('jurisdiction_id') }} is not null
  and {{ clean_text('neighbor_jurisdiction_id') }} is not null
