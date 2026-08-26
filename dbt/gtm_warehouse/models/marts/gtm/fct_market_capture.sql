-- Grain: month x contract type.
--
-- How much of the addressable installed base we have actually captured, how fast
-- we are capturing it, and how long it lasts at that pace. This is the series
-- behind a capture meter - the snapshot version is fct_module_whitespace.
--
-- Three numbers, and they answer genuinely different questions:
--
--   capture_rate       what share of the money on the table is ours already.
--                      A level, not a rate of change. It moves slowly and it is
--                      the one an exec should anchor on.
--   capture_velocity   what share of the *remaining* white space we converted
--                      this month. This is the one that reacts to whether anyone
--                      is actually working the base.
--   months_to_saturation  the remainder divided by the recent pace. The honest
--                      framing of "how much runway does cross-sell have left".
--
-- **Addressable here means the installed base only.** Captured plus white space
-- is what the current customers could pay us, not what the market could - the
-- 2,400-jurisdiction universe outside the customer list is not in this number.
-- That makes it a real capture rate against a real denominator rather than a
-- share of an invented total, and it is why the column is not called TAM.
--
-- New logos are excluded from velocity on purpose. A module that arrives with a
-- brand-new agency is land, not cross-sell, and counting it here would let a
-- strong new-business quarter disguise an expansion motion that had stopped.

with whitespace as (

    select * from {{ ref('int_module_whitespace') }}

),

by_month as (

    select
        month_start,
        contract_type,

        count(distinct account_id)                                  as customers,
        count(*) filter (where is_owned)                            as modules_attached,
        count(*) filter (where not is_owned)                        as modules_available,

        sum(current_module_arr)                                     as captured_arr,
        sum(whitespace_value)                                       as whitespace_arr,
        sum(whitespace_value_at_list)                               as whitespace_arr_at_list,

        count(*) filter (where is_newly_attached)                   as modules_captured,
        sum(current_module_arr) filter (where is_newly_attached)    as captured_this_month
    from whitespace
    group by month_start, contract_type

),

sequenced as (

    select
        *,
        captured_arr + whitespace_arr                               as addressable_arr,
        -- Velocity divides by what was available at the *start* of the month.
        -- Dividing by the closing balance would understate every month in which
        -- something was actually sold, which is precisely backwards.
        lag(whitespace_arr) over w                                  as opening_whitespace_arr,
        -- Monthly cross-sell is lumpy - a single military module add can be
        -- three times a quiet month - so the runway calculation runs off a
        -- trailing quarter rather than off whichever month you happen to open.
        avg(captured_this_month) over w3                            as captured_trailing_3m,
        sum(modules_captured) over w3                               as modules_captured_trailing_3m
    from by_month
    window
        w as (partition by contract_type order by month_start),
        w3 as (partition by contract_type order by month_start
               rows between 2 preceding and current row)

)

select
    contract_type || '-' || to_char(month_start, 'YYYYMM')          as market_capture_key,
    month_start,
    contract_type,

    customers,
    modules_attached,
    modules_available,

    captured_arr,
    whitespace_arr,
    whitespace_arr_at_list,
    addressable_arr,

    -- The level. What share of the installed base's potential is already ours.
    round((captured_arr / nullif(addressable_arr, 0))::numeric, 4)  as capture_rate,

    -- Headroom is the same fact upside down, and it is the one that travels in a
    -- planning conversation: how much more the base could be worth.
    round((whitespace_arr / nullif(captured_arr, 0))::numeric, 4)   as headroom_ratio,

    modules_captured,
    modules_captured_trailing_3m,
    coalesce(captured_this_month, 0)                                as captured_this_month,
    round(captured_trailing_3m::numeric, 0)                         as captured_trailing_3m,
    opening_whitespace_arr,

    -- The rate of change. Share of the opening remainder converted this month.
    round((
        coalesce(captured_this_month, 0) / nullif(opening_whitespace_arr, 0)
    )::numeric, 5)                                                  as capture_velocity,

    -- Runway. Null rather than infinity when nothing is moving, because a blank
    -- meter is honest and a very large number reads as a real forecast.
    case when captured_trailing_3m > 0
         then round((whitespace_arr / captured_trailing_3m)::numeric, 1)
    end                                                             as months_to_saturation,

    -- Sample-size discipline, same as everywhere else here: a velocity computed
    -- from two module adds is arithmetic, not a trend.
    --
    -- Judged on the trailing quarter rather than the single month, because that
    -- is the window the runway is computed over and because cross-sell in a
    -- segment of sixty agencies is genuinely a handful of events a month. On the
    -- month alone every segment failed the test, which tells the reader nothing
    -- except that the threshold was wrong.
    modules_captured_trailing_3m >= 5                               as is_reliable

from sequenced
