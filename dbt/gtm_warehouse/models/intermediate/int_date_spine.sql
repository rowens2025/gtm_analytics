-- A dense day/month calendar. Everything that needs "one row per period even
-- when nothing happened" densifies against this: the daily pipeline snapshot,
-- monthly ARR, the retention bridge. Without it, a month with no ARR movement
-- silently disappears instead of showing a flat line.

{{ config(materialized='table') }}

with spine as (

    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('" ~ var('spine_start_date') ~ "' as date)",
        end_date="cast('" ~ var('analysis_end_date') ~ "' as date) + 1"
    ) }}

)

select
    date_day::date                                              as date_day,
    date_trunc('month', date_day)::date                          as month_start,
    (date_trunc('month', date_day) + interval '1 month - 1 day')::date as month_end,
    date_trunc('quarter', date_day)::date                        as quarter_start,
    extract(year from date_day)::int                             as calendar_year,
    extract(month from date_day)::int                            as calendar_month,
    to_char(date_day, 'YYYY-MM')                                 as year_month,
    extract(dow from date_day)::int                              as day_of_week,
    extract(dow from date_day) in (0, 6)                         as is_weekend,

    -- State and local fiscal years run July-June, which is what drives the
    -- June and September budget-flush seasonality in this business.
    case when extract(month from date_day) >= 7
         then extract(year from date_day) + 1
         else extract(year from date_day) end::int               as fiscal_year,
    'FY' || case when extract(month from date_day) >= 7
                 then extract(year from date_day) + 1
                 else extract(year from date_day) end::int       as fiscal_year_label,
    'FY' || case when extract(month from date_day) >= 7
                 then extract(year from date_day) + 1
                 else extract(year from date_day) end::int
        || '-Q' || (((extract(month from date_day)::int - 7 + 12) % 12) / 3 + 1)::int as fiscal_quarter

from spine
where date_day <= {{ analysis_end_date() }}
