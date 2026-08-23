-- Grain: cohort month x dimension slice, over a trailing twelve-month window.
--
-- This is the model that answers "is NRR healthy because of expansion, because
-- of low churn, or both?" — literally, in points.
--
--     NRR = 100% + expansion% - contraction% - churn%
--     GRR = 100%              - contraction% - churn%
--
-- Because the components are expressed as a share of the *same* starting ARR,
-- they are additive: an NRR of 115% decomposes into, say, +25 points of
-- expansion against -6 contraction and -4 churn, and you can say out loud that
-- expansion is the driver and churn drag is minor.
--
-- Two things the calculation is strict about:
--
--  * The cohort is fixed at period start. Accounts that became customers *during*
--    the window are not in it. New logos are the single most common contaminant
--    of NRR, and including them can push a retention number above 100% while the
--    existing book is actually shrinking.
--  * Movement is summed only for cohort members, over months strictly after the
--    cohort month.
--
-- Sliced three ways (total, contract type, region, funding source) in one table
-- via a union, so the dashboard can drill without a different model per cut.

{% set slices = [
    ('Total',          "'All'",            "'All'"),
    ('Contract type',  'a.contract_type',  'a.contract_type'),
    ('Region',         'a.region',         'a.region'),
    ('Funding source', 'a.funding_source', 'a.funding_source')
] %}

with arr as (

    select * from {{ ref('int_account_arr_monthly') }}

),

movement as (

    select * from {{ ref('int_arr_movement') }}

),

accounts as (

    select account_id, contract_type, region, funding_source, segment
    from {{ ref('dim_accounts') }}

),

cohort_months as (

    -- Every month that has a full twelve months of history after it.
    select distinct month_start
    from arr
    where month_start <= (date_trunc('month', {{ analysis_end_date() }}) - interval '12 months')::date

),

{% for label, dim_expr, _ in slices %}
slice_{{ loop.index }} as (

    select
        c.month_start                                       as cohort_month,
        '{{ label }}'                                       as slice_type,
        {{ dim_expr }}                                      as slice_value,
        s.account_id,
        s.arr                                               as start_arr
    from cohort_months c
    join arr s on s.month_start = c.month_start and s.arr > 0
    join accounts a on a.account_id = s.account_id

){% if not loop.last %},{% endif %}
{% endfor %},

cohorts as (

    {% for label, _, _ in slices %}
    select * from slice_{{ loop.index }}
    {% if not loop.last %}union all{% endif %}
    {% endfor %}

),

cohort_totals as (

    select
        cohort_month,
        slice_type,
        slice_value,
        count(*)                                            as cohort_accounts,
        sum(start_arr)                                      as start_arr
    from cohorts
    group by cohort_month, slice_type, slice_value

),

cohort_movement as (

    select
        c.cohort_month,
        c.slice_type,
        c.slice_value,
        sum(m.expansion_arr)                                as expansion_arr,
        sum(m.contraction_arr)                              as contraction_arr,
        sum(m.churned_arr)                                  as churned_arr,
        count(distinct case when m.is_churn_event then m.account_id end) as churned_accounts
    from cohorts c
    join movement m
      on m.account_id = c.account_id
     and m.month_start >  c.cohort_month
     and m.month_start <= (c.cohort_month + interval '12 months')::date
    group by c.cohort_month, c.slice_type, c.slice_value

),

combined as (

    select
        t.cohort_month,
        (t.cohort_month + interval '12 months')::date       as period_end,
        t.slice_type,
        t.slice_value,
        t.cohort_accounts,
        t.start_arr,
        coalesce(mv.expansion_arr, 0)                       as expansion_arr,
        coalesce(mv.contraction_arr, 0)                     as contraction_arr,
        coalesce(mv.churned_arr, 0)                         as churned_arr,
        coalesce(mv.churned_accounts, 0)                    as churned_accounts
    from cohort_totals t
    left join cohort_movement mv
           on mv.cohort_month = t.cohort_month
          and mv.slice_type   = t.slice_type
          and mv.slice_value  = t.slice_value

),

decomposed as (

    select
        *,
        start_arr + expansion_arr - contraction_arr - churned_arr        as end_arr,
        expansion_arr   / nullif(start_arr, 0)                           as expansion_pct,
        contraction_arr / nullif(start_arr, 0)                           as contraction_pct,
        churned_arr     / nullif(start_arr, 0)                           as churn_pct,
        (start_arr + expansion_arr - contraction_arr - churned_arr)
            / nullif(start_arr, 0)                                       as nrr,
        (start_arr - contraction_arr - churned_arr)
            / nullif(start_arr, 0)                                       as grr
    from combined

)

select
    {{ dbt_utils.generate_surrogate_key(['cohort_month', 'slice_type', 'slice_value']) }} as retention_bridge_key,
    cohort_month,
    period_end,
    slice_type,
    slice_value,
    cohort_accounts,
    churned_accounts,

    start_arr,
    expansion_arr,
    contraction_arr,
    churned_arr,
    end_arr,

    round(expansion_pct::numeric,   4)                      as expansion_pct,
    round(contraction_pct::numeric, 4)                      as contraction_pct,
    round(churn_pct::numeric,       4)                      as churn_pct,
    round(nrr::numeric,             4)                      as nrr,
    round(grr::numeric,             4)                      as grr,

    round((churned_accounts::numeric / nullif(cohort_accounts, 0)), 4)  as logo_churn,
    1 - round((churned_accounts::numeric / nullif(cohort_accounts, 0)), 4) as logo_retention,

    -- The verdict, in one word. This is what the chat agent reads back.
    case
        when nrr < 1.0                                              then 'at-risk'
        when expansion_pct > 0.10
             and (contraction_pct + churn_pct) < 0.05               then 'both'
        when expansion_pct > (contraction_pct + churn_pct)          then 'expansion-led'
        when (contraction_pct + churn_pct) < 0.05                   then 'churn-light'
        else 'balanced'
    end                                                             as retention_driver,

    -- Sample size, always exposed: a 100% NRR on three accounts is not a fact.
    cohort_accounts                                                 as sample_size

from decomposed
where start_arr > 0
