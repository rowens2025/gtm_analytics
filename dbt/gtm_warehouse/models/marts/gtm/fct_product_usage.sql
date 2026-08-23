-- Grain: account x month.
--
-- Adoption and health for every paying account, including the ones sending no
-- events at all — a paying customer with zero usage is the loudest churn signal
-- there is, and it only appears because the grain is driven by ARR rather than
-- by the event stream.

with adoption as (

    select * from {{ ref('int_product_adoption') }}

),

accounts as (

    select * from {{ ref('dim_accounts') }}

)

select
    a.adoption_key                                              as product_usage_key,
    a.account_id                                                as account_key,
    a.account_id,
    a.month_start                                               as month_key,
    a.month_start,

    d.account_name,
    d.contract_type,
    d.segment,
    d.region,
    d.funding_source,
    d.tier,

    a.arr,
    a.seats,
    a.module_count,

    a.event_count,
    a.active_users,
    a.features_used,
    a.session_count,
    a.last_event_at,

    a.utilisation,
    a.feature_adoption,
    a.momentum,
    a.health_score,
    a.health_band,

    a.event_count > 0                                           as is_active_account,
    a.event_count = 0                                           as is_silent_account,
    a.health_band = 'At risk'                                   as is_at_risk

from adoption a
left join accounts d on d.account_id = a.account_id
