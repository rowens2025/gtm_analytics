-- The stage-change log. Exports duplicate rows occasionally, so it is deduped on
-- the change id; everything downstream assumes one row per transition.
with source as (

    select * from {{ source('raw_salesforce', 'opportunity_field_history') }}

),

deduped as (

    select *,
        row_number() over (partition by "Id" order by _loaded_at) as _row
    from source

)

select
    {{ clean_text('"Id"') }}                as stage_change_id,
    {{ clean_text('"OpportunityId"') }}     as opportunity_id,
    {{ clean_text('"Field"') }}             as field_name,
    {{ normalize_stage('"OldValue"') }}     as old_stage,
    {{ normalize_stage('"NewValue"') }}     as new_stage,
    {{ parse_timestamp('"CreatedDate"') }}  as changed_at

from deduped
where _row = 1
  and {{ clean_text('"Id"') }} is not null
