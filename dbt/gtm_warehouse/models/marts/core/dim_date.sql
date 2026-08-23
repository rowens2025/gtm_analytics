-- Calendar dimension. Fiscal columns matter more than calendar ones here: this
-- business's seasonality is driven by state/local fiscal years ending 30 June
-- and federal ones ending 30 September, not by the calendar quarter.

select
    date_day                                as date_key,
    date_day,
    month_start,
    month_end,
    quarter_start,
    year_month,
    calendar_year,
    calendar_month,
    to_char(date_day, 'Mon')                as month_name,
    day_of_week,
    is_weekend,
    fiscal_year,
    fiscal_year_label,
    fiscal_quarter,
    -- The two budget-flush months, when government deals bunch up.
    calendar_month in (6, 9)                as is_fiscal_year_end_month
from {{ ref('int_date_spine') }}
