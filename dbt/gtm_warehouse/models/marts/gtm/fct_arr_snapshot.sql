-- Grain: one row per account per month.
--
-- The ARR fact everything financial reads from. Agency attributes are joined on
-- so ARR can be cut by contract type, region or funding source without a second
-- hop, and the running total makes "ARR by month" a single-column read.

with arr as (

    select * from {{ ref('int_account_arr_monthly') }}

),

accounts as (

    select * from {{ ref('dim_accounts') }}

)

select
    {{ dbt_utils.generate_surrogate_key(['a.account_id', 'a.month_start']) }} as arr_snapshot_key,
    a.account_id                                            as account_key,
    a.account_id,
    a.month_start                                           as month_key,
    a.month_start,

    d.account_name,
    d.contract_type,
    d.segment,
    d.region,
    d.funding_source,
    d.tier,
    d.jurisdiction_id,

    a.arr,
    a.mrr,
    a.seats,
    a.module_count,
    a.addon_count,
    a.has_addon,
    a.core_arr,
    a.addon_arr,

    a.arr > 0                                               as is_active,
    round(a.arr / nullif(a.seats, 0), 2)                    as arr_per_seat,

    -- Months since this agency first went live: the cohort axis for retention.
    (date_part('year',  age(a.month_start, d.first_live_date)) * 12
   +  date_part('month', age(a.month_start, d.first_live_date)))::int as tenure_months

from arr a
left join accounts d on d.account_id = a.account_id
