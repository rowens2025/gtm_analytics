-- The market model has to describe the same company the revenue models do.
--
-- Three things can silently drift here, and each one changes a headline number
-- without changing a row count:
--
--   1. The universe. int_jurisdiction_market left-joins accounts, leads,
--      opportunities and the adjacency graph onto the jurisdiction file. Any one
--      of those joining more than once would inflate the denominator, and
--      penetration would fall without a single customer being lost.
--   2. The customer count. Penetration divides by the universe but multiplies
--      nothing: if it counts customers differently from fct_arr_snapshot, the
--      market share it reports is of a different company.
--   3. The captured ARR. Same argument, in money. Value capture rate is
--      captured over total, so an ARR that does not tie makes the share wrong at
--      both ends.
--
-- The customer-count check is the one with history. The date-based
-- is_active_customer flag and the month-boundary ARR definition disagree by
-- eighteen agencies today, and the white-space models were briefly built on the
-- first while pricing on the second. That bug is documented in
-- assert_whitespace_ties_to_arr; this test stops the market half acquiring its
-- own version of it.

with universe as (

    select count(*) as jurisdictions
    from {{ ref('stg_geo__jurisdictions') }}

),

penetration as (

    select
        sum(jurisdictions)      as jurisdictions,
        sum(live_customers)     as live_customers,
        sum(captured_arr)       as captured_arr
    from {{ ref('fct_market_penetration') }}

),

snapshot as (

    select
        count(*)    as live_customers,
        sum(arr)    as captured_arr
    from {{ ref('fct_arr_snapshot') }}
    where month_start = (select max(month_start) from {{ ref('fct_arr_snapshot') }})
      and is_active

),

targets as (

    select count(*) as unwon_jurisdictions
    from {{ ref('fct_jurisdiction_targets') }}

),

assertions as (

    select
        'jurisdiction universe'                     as assertion,
        u.jurisdictions::numeric                    as expected,
        p.jurisdictions::numeric                    as actual
    from universe u cross join penetration p

    union all

    select
        'live customers vs fct_arr_snapshot',
        s.live_customers::numeric,
        p.live_customers::numeric
    from snapshot s cross join penetration p

    union all

    -- To the cent, for the same reason the ARR bridge is: these are numerics
    -- from a division by twelve, and exact equality would fail on floating-point
    -- dust rather than on a modelling error.
    select
        'captured ARR vs fct_arr_snapshot',
        round(s.captured_arr::numeric, 2),
        round(p.captured_arr::numeric, 2)
    from snapshot s cross join penetration p

    union all

    -- Every jurisdiction is either billing today or on the target list. Nothing
    -- may fall between the two, which is what would happen if the target list
    -- and the penetration model ever disagreed about who counts as a customer.
    select
        'customers plus targets covers the universe',
        u.jurisdictions::numeric,
        (p.live_customers + t.unwon_jurisdictions)::numeric
    from universe u cross join penetration p cross join targets t

)

select assertion, expected, actual, actual - expected as discrepancy
from assertions
where expected is distinct from actual
