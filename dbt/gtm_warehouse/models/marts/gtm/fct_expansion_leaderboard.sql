-- Grain: one row per customer account.
--
-- "Which customers expanded the most — and least?" ranked and drillable, with
-- the acquisition context attached so an expansion story can be traced back to
-- how the agency was won in the first place.
--
-- net_expansion_arr is deliberately expansion less contraction and excludes
-- churn: an account that grew for a year and then left should still read as a
-- strong expander with a churn flag next to it, not be netted to nothing.

with movement as (

    select
        account_id,
        sum(expansion_arr)                                      as expansion_arr,
        sum(contraction_arr)                                    as contraction_arr,
        sum(churned_arr)                                        as churned_arr,
        sum(reactivation_arr)                                   as reactivation_arr,
        count(*) filter (where movement_type = 'Expansion')     as expansion_events,
        count(*) filter (where movement_type = 'Contraction')   as contraction_events,
        max(case when movement_type = 'Expansion' then month_start end)   as last_expansion_month,
        min(case when movement_type = 'New' then month_start end)         as first_arr_month
    from {{ ref('int_arr_movement') }}
    group by account_id

),

accounts as (

    select * from {{ ref('dim_accounts') }}

),

acquisition as (

    select
        account_id,
        first_arr,
        total_cac,
        acquiring_source,
        had_foothold_at_close,
        rep_name                                                as acquiring_rep
    from {{ ref('fct_customer_acquisition') }}

),

health as (

    select distinct on (account_id)
        account_id,
        health_score,
        health_band
    from {{ ref('fct_product_usage') }}
    order by account_id, month_start desc

),

combined as (

    select
        d.account_id,
        d.account_name,
        d.contract_type,
        d.segment,
        d.region,
        d.funding_source,
        d.tier,
        d.is_active_customer,
        d.first_live_date,
        d.tenure_days,
        d.current_arr,

        coalesce(m.expansion_arr, 0)                            as expansion_arr,
        coalesce(m.contraction_arr, 0)                          as contraction_arr,
        coalesce(m.churned_arr, 0)                              as churned_arr,
        coalesce(m.reactivation_arr, 0)                         as reactivation_arr,
        coalesce(m.expansion_arr, 0) - coalesce(m.contraction_arr, 0) as net_expansion_arr,
        coalesce(m.expansion_events, 0)                         as expansion_events,
        coalesce(m.contraction_events, 0)                       as contraction_events,
        m.last_expansion_month,

        acq.first_arr,
        acq.total_cac,
        acq.acquiring_source,
        acq.acquiring_rep,
        acq.had_foothold_at_close,

        h.health_score,
        h.health_band
    from accounts d
    join movement m on m.account_id = d.account_id
    left join acquisition acq on acq.account_id = d.account_id
    left join health h        on h.account_id = d.account_id
    where d.is_customer

)

select
    account_id                                                  as account_key,
    *,

    round((net_expansion_arr / nullif(first_arr, 0))::numeric, 3)    as expansion_multiple,
    round((current_arr / nullif(first_arr, 0))::numeric, 3)          as arr_multiple,
    round((net_expansion_arr / nullif(tenure_days, 0) * 365)::numeric, 0) as annualised_net_expansion,

    row_number() over (order by (coalesce(expansion_arr, 0) - coalesce(contraction_arr, 0)) desc)
                                                                as expansion_rank,
    row_number() over (order by (coalesce(expansion_arr, 0) - coalesce(contraction_arr, 0)) asc)
                                                                as contraction_rank,
    row_number() over (order by total_cac desc nulls last)      as cac_rank,

    case
        when net_expansion_arr > 0 and churned_arr = 0 then 'Growing'
        when net_expansion_arr > 0 and churned_arr > 0 then 'Grew then churned'
        when net_expansion_arr < 0 and churned_arr > 0 then 'Shrank then churned'
        when net_expansion_arr < 0                     then 'Shrinking'
        when churned_arr > 0                           then 'Churned flat'
        else 'Flat'
    end                                                         as account_trajectory

from combined
