-- White space must be measured against the real installed base, exactly.
--
-- fct_module_whitespace decides who counts as a customer and what each of them
-- currently pays. Both have to agree with fct_arr_snapshot, because the moment
-- they drift the headroom ratio is dividing a modelled opportunity by the wrong
-- book of business and every segment comparison built on it tilts.
--
-- The failure this is really guarding against already happened once. An earlier
-- version took its population from int_customer_windows.is_active_customer,
-- which is date-based, while pricing ownership at the month boundary — so
-- agencies that signed mid-month arrived as customers owning none of the five
-- modules and contributed a full catalogue of white space they had in fact just
-- bought. Eighteen of them were worth about $4M of opportunity that did not
-- exist. Nothing about that was visible in a row count or a not-null test.
--
-- Singular rather than generic: it asserts a relationship between two models.

with snapshot as (

    select
        account_id,
        arr
    from {{ ref('fct_arr_snapshot') }}
    where month_start = (select max(month_start) from {{ ref('fct_arr_snapshot') }})
      and is_active

),

whitespace as (

    select
        account_id,
        sum(current_module_arr) as arr
    from {{ ref('fct_module_whitespace') }}
    group by account_id

)

select
    coalesce(s.account_id, w.account_id)    as account_id,
    s.arr                                   as snapshot_arr,
    w.arr                                   as whitespace_arr,
    coalesce(w.arr, 0) - coalesce(s.arr, 0) as discrepancy
from snapshot s
full outer join whitespace w on w.account_id = s.account_id
-- Rounded to the cent for the same reason the ARR bridge is: these are numerics
-- derived from a division by twelve, and an exact equality would fail on
-- floating-point dust rather than on a modelling error.
where s.account_id is null
   or w.account_id is null
   or round(coalesce(s.arr, 0)::numeric, 2) <> round(coalesce(w.arr, 0)::numeric, 2)
