-- Grain: region.
--
-- How much of the market exists, how much of it we have, and what the rest
-- would be worth at the rate agencies here actually land. The outside-market
-- counterpart to fct_market_capture, which measures the same idea inside the
-- customer list.
--
-- Read the two together and they answer different halves of one question.
-- Capture rate says we hold 76% of what our current customers could pay us;
-- penetration says those customers are 17% of the jurisdictions that exist. A
-- business can look nearly finished on the first number and barely started on
-- the second, and this one is why.
--
-- **The value estimate is per jurisdiction, not per capita.** The jurisdiction
-- file has no size attribute, so every slot is weighted the same and a state
-- capital counts once, exactly as a small rural district does. A population or
-- budget file would fix that and there is not one here.
--
-- **The engaged third is not a random sample of the universe.** Sales worked the
-- 800 jurisdictions it judged most winnable first, so valuing the untouched
-- 1,600 at what the worked ones landed is an upper bound rather than a neutral
-- estimate. Nothing in the data can measure that selection, so it is stated
-- rather than corrected.

with market as (

    select * from {{ ref('int_jurisdiction_market') }}

),

-- What an agency in this region landed at, from the deals that actually closed.
-- Median rather than mean, the same choice int_module_whitespace makes: landed
-- ARR runs from a $114k municipal deal to a $361k military one, and the mean
-- follows whichever segment happened to sign.
landed as (

    select
        region,
        percentile_cont(0.5) within group (order by first_arr::double precision) as median_landed_arr,
        avg(first_arr)                                                           as mean_landed_arr,
        count(*)                                                                 as landed_sample_size
    from {{ ref('fct_customer_acquisition') }}
    where first_arr > 0
    group by region

),

by_region as (

    select
        region,
        count(*)                                                    as jurisdictions,
        count(*) filter (where has_crm_presence)                    as worked,
        count(*) filter (where has_ever_billed)                     as ever_won,
        count(*) filter (where is_live_customer)                    as live_customers,
        count(*) filter (where market_status = 'Lapsed')            as lapsed,
        count(*) filter (where market_status = 'Engaged')           as engaged_never_won,
        count(*) filter (where market_status = 'Untouched')         as untouched,
        count(*) filter (where not is_live_customer and has_foothold) as footholded_targets,
        sum(current_arr)                                            as captured_arr
    from market
    group by region

)

select
    r.region                                                        as region_key,
    r.region,

    r.jurisdictions,
    r.worked,
    r.ever_won,
    r.live_customers,
    r.lapsed,
    r.engaged_never_won,
    r.untouched,

    -- Three rates that are routinely collapsed into one and should not be.
    -- Coverage is a sales-capacity question, conversion is an execution
    -- question, and penetration is the product of the two plus retention.
    round((r.worked::numeric / nullif(r.jurisdictions, 0)), 4)       as coverage_rate,
    round((r.ever_won::numeric / nullif(r.worked, 0)), 4)            as conversion_of_worked,
    round((r.live_customers::numeric / nullif(r.jurisdictions, 0)), 4) as penetration_rate,
    round((r.live_customers::numeric / nullif(r.ever_won, 0)), 4)    as retention_of_won,

    r.captured_arr,
    round(l.median_landed_arr::numeric, 0)                           as expected_landed_arr,
    round(l.mean_landed_arr::numeric, 0)                             as mean_landed_arr,
    l.landed_sample_size,

    -- Everything we do not currently bill, at what a won agency here lands at.
    -- Lapsed and engaged jurisdictions are in this number as well as untouched
    -- ones: they are all revenue we do not have.
    r.jurisdictions - r.live_customers                               as unwon_jurisdictions,
    round((r.jurisdictions - r.live_customers) * l.median_landed_arr::numeric, 0)
                                                                     as remaining_market_value,
    round(r.captured_arr::numeric + (r.jurisdictions - r.live_customers) * l.median_landed_arr::numeric, 0)
                                                                     as total_market_value,
    round(
        (r.captured_arr / nullif(
            r.captured_arr + (r.jurisdictions - r.live_customers) * l.median_landed_arr, 0
        ))::numeric, 4
    )                                                                as value_capture_rate,

    -- The warm half of the remainder: jurisdictions we do not bill that sit next
    -- to one we do. Worth separating because the foothold effect on win rate is
    -- measured rather than assumed, and for municipal deals it doubles the rate.
    r.footholded_targets,
    round(r.footholded_targets * l.median_landed_arr::numeric, 0)    as footholded_target_value,

    -- The median rests on this many closed-won deals. Every region clears it
    -- comfortably today; the flag is here so a thinner slice cannot quietly
    -- price a whole region off a handful of deals.
    l.landed_sample_size >= 20                                       as is_reliable

from by_region r
left join landed l on l.region = r.region
