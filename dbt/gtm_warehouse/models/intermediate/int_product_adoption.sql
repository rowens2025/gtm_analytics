-- Product adoption and a health score, at account-month.
--
-- The grain is driven by ARR, not by usage: an account that pays but sends no
-- events must appear with zero activity, because a silent customer is the
-- signal, not the absence of a row. Joining the other way round would hide
-- exactly the accounts about to churn.
--
-- health_score blends three things a renewal conversation actually turns on:
--
--   utilisation  active users / seats paid for   (are they using what they bought)
--   breadth      distinct features / catalogue   (is it embedded or single-purpose)
--   momentum     this month vs the prior three   (is engagement growing or fading)
--
-- Momentum is what makes the score predictive rather than descriptive — usage
-- decays for a few months before a non-renewal, so a score built only on
-- utilisation and breadth stays green right up until the account is gone.

with arr_months as (

    select * from {{ ref('int_account_arr_monthly') }}

),

events as (

    select * from {{ ref('stg_product__usage_events') }}
    where event_at is not null

),

feature_catalogue as (

    select count(distinct feature)::numeric as total_features from events

),

monthly_usage as (

    select
        account_id,
        date_trunc('month', event_at)::date              as month_start,
        count(*)                                         as event_count,
        count(distinct product_user_id)                  as active_users,
        count(distinct feature)                          as features_used,
        count(distinct session_id)                       as session_count,
        max(event_at)                                    as last_event_at
    from events
    group by account_id, date_trunc('month', event_at)::date

),

joined as (

    select
        a.account_id,
        a.month_start,
        a.arr,
        a.seats,
        a.module_count,
        coalesce(u.event_count, 0)      as event_count,
        coalesce(u.active_users, 0)     as active_users,
        coalesce(u.features_used, 0)    as features_used,
        coalesce(u.session_count, 0)    as session_count,
        u.last_event_at
    from arr_months a
    left join monthly_usage u
           on u.account_id = a.account_id
          and u.month_start = a.month_start
    where a.arr > 0

),

with_momentum as (

    select
        *,
        avg(event_count) over (
            partition by account_id
            order by month_start
            rows between 3 preceding and 1 preceding
        )                                                as trailing_avg_events
    from joined

),

scored as (

    select
        w.*,
        fc.total_features,
        least(1.0, w.active_users::numeric / nullif(w.seats, 0))         as utilisation,
        w.features_used::numeric / nullif(fc.total_features, 0)          as breadth,
        case
            when w.trailing_avg_events is null or w.trailing_avg_events = 0 then 0.6
            else least(1.5, w.event_count::numeric / w.trailing_avg_events)
        end                                                             as momentum_raw
    from with_momentum w
    cross join feature_catalogue fc

)

select
    {{ dbt_utils.generate_surrogate_key(['account_id', 'month_start']) }} as adoption_key,
    account_id,
    month_start,
    arr,
    seats,
    module_count,
    event_count,
    active_users,
    features_used,
    session_count,
    last_event_at,

    round(coalesce(utilisation, 0)::numeric, 3)                     as utilisation,
    round(coalesce(breadth, 0)::numeric, 3)                         as feature_adoption,
    round((momentum_raw / 1.5)::numeric, 3)                         as momentum,

    round((100 * (
          0.40 * coalesce(utilisation, 0)
        + 0.30 * coalesce(breadth, 0)
        + 0.30 * (momentum_raw / 1.5)
    ))::numeric, 1)                                                 as health_score,

    case
        when 100 * (0.40 * coalesce(utilisation, 0)
                  + 0.30 * coalesce(breadth, 0)
                  + 0.30 * (momentum_raw / 1.5)) >= 60 then 'Healthy'
        when 100 * (0.40 * coalesce(utilisation, 0)
                  + 0.30 * coalesce(breadth, 0)
                  + 0.30 * (momentum_raw / 1.5)) >= 35 then 'Watch'
        else 'At risk'
    end                                                             as health_band

from scored
