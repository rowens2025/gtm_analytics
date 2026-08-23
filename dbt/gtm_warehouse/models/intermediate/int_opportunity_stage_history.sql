-- One row per opportunity per stage occupied, with time-in-stage.
--
-- The stage-change log records *transitions*; what analysis needs is *residency*.
-- The opening Prospecting row has no transition to announce it, so it is
-- synthesised from the opportunity's created date — miss that and every
-- opportunity loses its first stage and Prospecting conversion is unmeasurable.
--
-- Open deals get an exit of null and are measured to the analysis date, flagged
-- `is_current_stage`, which is what "where do deals stall?" reads.

with opportunities as (

    select * from {{ ref('stg_salesforce__opportunities') }}

),

transitions as (

    select * from {{ ref('stg_salesforce__opportunity_stage_history') }}
    where field_name = 'StageName'

),

stage_entries as (

    -- Every deal starts life in Prospecting when it is created.
    select
        opportunity_id,
        'Prospecting'   as stage_name,
        created_at      as entered_at
    from opportunities

    union all

    select
        opportunity_id,
        new_stage       as stage_name,
        changed_at      as entered_at
    from transitions
    where new_stage is not null

),

sequenced as (

    select
        opportunity_id,
        stage_name,
        entered_at,
        lead(entered_at) over (partition by opportunity_id order by entered_at) as exited_at,
        row_number()     over (partition by opportunity_id order by entered_at) as stage_sequence
    from stage_entries

),

final as (

    select
        {{ dbt_utils.generate_surrogate_key(['s.opportunity_id', 's.stage_sequence']) }} as stage_history_key,
        s.opportunity_id,
        s.stage_name,
        s.stage_sequence,
        s.entered_at,
        s.exited_at,

        s.stage_name in ('Closed Won', 'Closed Lost')                       as is_terminal_stage,
        s.exited_at is null and s.stage_name not in ('Closed Won', 'Closed Lost')
                                                                            as is_current_stage,

        -- Terminal stages have no dwell time; open stages are measured to today.
        case
            when s.stage_name in ('Closed Won', 'Closed Lost') then 0
            else extract(epoch from (
                     coalesce(s.exited_at, {{ analysis_end_date() }}::timestamp) - s.entered_at
                 )) / 86400.0
        end                                                                 as days_in_stage,

        case s.stage_name
            when 'Prospecting'       then 1
            when 'Qualification'     then 2
            when 'RFP/Proposal'      then 3
            when 'Pilot'             then 4
            when 'Legal/Procurement' then 5
            when 'Closed Won'        then 6
            when 'Closed Lost'       then 6
        end                                                                 as stage_order,

        o.account_id,
        o.owner_id,
        o.amount,
        o.opportunity_type,
        o.lead_source,
        o.procurement_type,
        o.is_won,
        o.is_closed,
        o.close_date
    from sequenced s
    join opportunities o using (opportunity_id)

)

select * from final
