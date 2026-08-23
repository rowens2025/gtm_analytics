-- Agency dimension: current attributes, plus the customer-lifecycle facts that
-- almost every question needs alongside them (are they live, since when, what do
-- they pay us now, how healthy are they).
--
-- Current-state only. Point-in-time attributes come from int_account_scd, which
-- fct_opportunities already resolves at close date — a dimension that silently
-- restated itself every time an agency changed tier would make every historical
-- report irreproducible.

with accounts as (

    select * from {{ ref('stg_salesforce__accounts') }}

),

geography as (

    select * from {{ ref('int_region_hierarchy') }}

),

windows as (

    select * from {{ ref('int_customer_windows') }}

),

latest_arr as (

    select distinct on (account_id)
        account_id,
        month_start     as arr_as_of_month,
        arr             as current_arr,
        seats           as current_seats,
        module_count    as current_module_count
    from {{ ref('int_account_arr_monthly') }}
    order by account_id, month_start desc

),

latest_health as (

    select distinct on (account_id)
        account_id,
        health_score    as current_health_score,
        health_band     as current_health_band,
        feature_adoption as current_feature_adoption
    from {{ ref('int_product_adoption') }}
    order by account_id, month_start desc

),

lifetime as (

    select
        account_id,
        sum(expansion_arr)      as lifetime_expansion_arr,
        sum(contraction_arr)    as lifetime_contraction_arr,
        sum(churned_arr)        as lifetime_churned_arr,
        count(*) filter (where movement_type = 'Expansion')   as expansion_events,
        count(*) filter (where movement_type = 'Contraction') as contraction_events
    from {{ ref('int_arr_movement') }}
    group by account_id

)

select
    a.account_id                                            as account_key,
    a.account_id,
    a.account_name,
    a.contract_type,
    a.segment,
    a.region,
    a.billing_state,
    a.funding_source,
    a.tier,
    a.jurisdiction_id,
    g.jurisdiction_name,
    g.parent_region_id,
    a.created_at                                            as account_created_at,

    -- Land-and-expand context.
    g.neighbouring_agencies,
    g.neighbouring_customers,
    g.neighbourhood_penetration,

    -- Lifecycle.
    w.account_id is not null                                as is_customer,
    coalesce(w.is_active_customer, false)                   as is_active_customer,
    w.first_live_date,
    w.last_live_date,
    case when w.first_live_date is not null
         then ({{ analysis_end_date() }} - w.first_live_date) end as tenure_days,

    -- Current commercials.
    coalesce(r.current_arr, 0)                              as current_arr,
    coalesce(r.current_seats, 0)                            as current_seats,
    coalesce(r.current_module_count, 0)                     as current_module_count,
    h.current_health_score,
    h.current_health_band,
    h.current_feature_adoption,

    -- Lifetime movement.
    coalesce(l.lifetime_expansion_arr, 0)                   as lifetime_expansion_arr,
    coalesce(l.lifetime_contraction_arr, 0)                 as lifetime_contraction_arr,
    coalesce(l.lifetime_churned_arr, 0)                     as lifetime_churned_arr,
    coalesce(l.lifetime_expansion_arr, 0)
        - coalesce(l.lifetime_contraction_arr, 0)           as lifetime_net_expansion_arr,
    coalesce(l.expansion_events, 0)                         as expansion_events,
    coalesce(l.contraction_events, 0)                       as contraction_events

from accounts a
left join geography g   on g.account_id = a.account_id
left join windows w     on w.account_id = a.account_id
left join latest_arr r  on r.account_id = a.account_id
left join latest_health h on h.account_id = a.account_id
left join lifetime l    on l.account_id = a.account_id
