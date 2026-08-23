-- Sales rep dimension, with quota context attached so attainment and pipeline
-- coverage are one join away rather than a three-model detour.

with reps as (

    select * from {{ ref('stg_salesforce__users') }}

),

quotas as (

    select
        rep_id,
        sum(quota_amount)                                   as lifetime_quota,
        avg(quota_amount)                                   as avg_quarterly_quota,
        count(distinct fiscal_period)                       as quota_periods
    from {{ ref('stg_ops__quotas') }}
    group by rep_id

),

performance as (

    select
        rep_id,
        count(*)                                            as total_opportunities,
        count(*) filter (where is_won)                      as won_opportunities,
        count(*) filter (where is_closed and not is_won)    as lost_opportunities,
        count(*) filter (where is_open)                     as open_opportunities,
        sum(amount) filter (where is_won)                   as lifetime_bookings,
        sum(amount) filter (where is_open)                  as open_pipeline,
        avg(sales_cycle_days) filter (where is_won)         as avg_cycle_days_won,
        avg(amount) filter (where is_won)                   as avg_won_acv
    from {{ ref('int_opportunity_enriched') }}
    group by rep_id

)

select
    r.rep_id                                                as rep_key,
    r.rep_id,
    r.rep_name,
    r.team,
    r.region,
    r.is_active,
    r.created_at                                            as hired_at,

    coalesce(q.lifetime_quota, 0)                           as lifetime_quota,
    q.avg_quarterly_quota,
    coalesce(q.quota_periods, 0)                            as quota_periods,

    coalesce(p.total_opportunities, 0)                      as total_opportunities,
    coalesce(p.won_opportunities, 0)                        as won_opportunities,
    coalesce(p.lost_opportunities, 0)                       as lost_opportunities,
    coalesce(p.open_opportunities, 0)                       as open_opportunities,
    coalesce(p.lifetime_bookings, 0)                        as lifetime_bookings,
    coalesce(p.open_pipeline, 0)                            as open_pipeline,
    p.avg_cycle_days_won,
    p.avg_won_acv,

    round(
        p.won_opportunities::numeric
        / nullif(p.won_opportunities + p.lost_opportunities, 0), 4
    )                                                       as lifetime_win_rate,
    round(
        p.lifetime_bookings::numeric / nullif(q.lifetime_quota, 0), 4
    )                                                       as lifetime_quota_attainment

from reps r
left join quotas q      on q.rep_id = r.rep_id
left join performance p on p.rep_id = r.rep_id
