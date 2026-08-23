-- Grain: one row per account per month.
--
-- The ARR waterfall. Every dashboard bridge, every NRR calculation and the
-- expansion leaderboard read from this table. The five movement columns are
-- mutually exclusive and, summed, reconcile exactly to net_change — proven by
-- the singular test assert_arr_movement_reconciles rather than assumed.

with movement as (

    select * from {{ ref('int_arr_movement') }}

),

accounts as (

    select * from {{ ref('dim_accounts') }}

)

select
    m.arr_movement_key,
    m.account_id                                            as account_key,
    m.account_id,
    m.month_start                                           as month_key,
    m.month_start,

    d.account_name,
    d.contract_type,
    d.segment,
    d.region,
    d.funding_source,
    d.tier,

    m.arr,
    m.prior_arr,
    m.seats,
    m.module_count,

    m.movement_type,
    m.new_arr,
    m.expansion_arr,
    m.contraction_arr,
    m.churned_arr,
    m.reactivation_arr,
    m.net_change,

    -- Signed gross movement, for a bridge chart that wants one column.
    m.new_arr + m.expansion_arr + m.reactivation_arr        as gross_gain,
    m.contraction_arr + m.churned_arr                       as gross_loss,

    m.is_churn_event,
    m.is_acquisition_event,
    m.is_active,

    case when m.is_churn_event then 1 else 0 end            as churned_logo_count,
    case when m.movement_type = 'New' then 1 else 0 end     as new_logo_count

from movement m
left join accounts d on d.account_id = m.account_id
