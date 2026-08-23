-- Stage history must be a coherent, ordered walk per opportunity.
--
-- Three ways the reconstruction could be wrong, all of which would silently
-- corrupt time-in-stage and stage conversion:
--
--   1. A stage exited before it was entered (negative dwell) — an ordering bug.
--   2. More than one current (un-exited) non-terminal stage on a deal — the
--      lead() window lost a row.
--   3. A closed opportunity whose history never reaches a terminal stage —
--      the synthesised Prospecting row or a transition went missing.

with history as (

    select * from {{ ref('fct_opportunity_stage_history') }}

),

negative_dwell as (

    select
        opportunity_id,
        stage_name,
        days_in_stage,
        'stage exited before it was entered' as failure_reason
    from history
    where exited_at is not null
      and exited_at < entered_at

),

multiple_current as (

    select
        opportunity_id,
        max(stage_name)                 as stage_name,
        count(*)::numeric               as days_in_stage,
        'more than one current stage'   as failure_reason
    from history
    where is_current_stage
    group by opportunity_id
    having count(*) > 1

),

closed_without_terminal as (

    select
        opportunity_id,
        max(stage_name)                             as stage_name,
        0::numeric                                  as days_in_stage,
        'closed deal never reaches a terminal stage' as failure_reason
    from history
    where is_closed
    group by opportunity_id
    having bool_or(is_terminal_stage) = false

)

select * from negative_dwell
union all
select * from multiple_current
union all
select * from closed_without_terminal
