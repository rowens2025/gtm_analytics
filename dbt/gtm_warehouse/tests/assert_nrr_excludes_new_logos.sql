-- NRR must be computed on a fixed starting cohort, with new logos excluded.
--
-- The failure this guards against is the most common way a retention number gets
-- quietly inflated: letting customers acquired *during* the period into the
-- numerator. Do that and NRR can read 130% while the existing book is shrinking.
--
-- Two assertions:
--
--   1. GRR can never exceed 100%. It has no expansion term, so if it does, new
--      or reactivated revenue has leaked into the numerator.
--   2. NRR must equal 1 + expansion% - contraction% - churn%. If the identity
--      does not hold, the components and the headline were computed over
--      different populations.

with bridge as (

    select * from {{ ref('fct_retention_bridge') }}

),

violations as (

    select
        cohort_month,
        slice_type,
        slice_value,
        start_arr,
        nrr,
        grr,
        expansion_pct,
        contraction_pct,
        churn_pct,
        round((1 + expansion_pct - contraction_pct - churn_pct)::numeric, 3) as nrr_from_components,
        case
            when grr > 1.0001 then 'GRR above 100% - new or reactivated ARR has leaked into the cohort'
            else 'NRR does not equal its decomposed components'
        end                                                                 as failure_reason
    from bridge
    where grr > 1.0001
       or abs(nrr - (1 + expansion_pct - contraction_pct - churn_pct)) > 0.001

)

select * from violations
