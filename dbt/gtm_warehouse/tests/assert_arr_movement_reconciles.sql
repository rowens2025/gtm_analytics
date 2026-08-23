-- The ARR bridge must tie out, exactly.
--
-- For every account-month, the five movement buckets must sum to the change in
-- the ARR snapshot. If they do not, the waterfall on the dashboard is lying:
-- either a bucket is double-counting a change, or a movement (usually churn,
-- because the account simply stops appearing) is being dropped.
--
-- This is the test that makes the ARR story trustworthy, and it is a singular
-- test rather than a generic one because it asserts a relationship *between* two
-- models rather than a property of one column.

with movement as (

    select
        account_id,
        month_start,
        arr,
        prior_arr,
        new_arr + expansion_arr + reactivation_arr - contraction_arr - churned_arr as bucket_sum,
        arr - prior_arr                                                            as snapshot_delta
    from {{ ref('fct_arr_movement') }}

)

select
    account_id,
    month_start,
    prior_arr,
    arr,
    bucket_sum,
    snapshot_delta,
    bucket_sum - snapshot_delta as discrepancy
from movement
-- Rounded to the cent: these are numerics derived from division by 12, so an
-- exact equality test would fail on floating-point dust rather than on a real
-- modelling error.
where round(bucket_sum::numeric, 2) <> round(snapshot_delta::numeric, 2)
