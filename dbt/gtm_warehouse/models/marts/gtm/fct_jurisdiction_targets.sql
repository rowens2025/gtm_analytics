-- Grain: one row per jurisdiction we do not currently bill.
--
-- The working list behind the penetration number: who is left, how warm each
-- one is, and what it is worth attempting. fct_market_penetration sizes the
-- remainder; this is the remainder itself, sorted.
--
-- Warmth is the measured foothold effect, not a guess. int_foothold counts
-- neighbouring jurisdictions that were live when a lead appeared, and
-- fct_foothold turns that into a win-rate multiplier per contract type. For
-- municipal agencies it is 2.0x, for state agencies 0.97x, and the second
-- number matters as much as the first: the effect is real in some segments and
-- absent in others, so a target list that assumed a uniform neighbourhood bonus
-- would misrank the whole state-agency book.
--
-- **Expected value here is a ranking device, not a forecast.** It multiplies
-- what a won agency in the region landed at by the win rate measured for its
-- segment and foothold state. Both inputs are averages over closed deals, the
-- jurisdiction's own size is unknown, and no attempt is modelled as costing
-- anything. It orders a call list honestly; it does not belong in a plan.
--
-- It also ties, in large blocks, and that is the honest outcome rather than a
-- defect to smooth over. Region, segment and foothold state are the only
-- discriminators the data has, so every untouched jurisdiction in one region
-- shares a value. Splitting the foothold rate three ways to break the ties was
-- tried and abandoned: 'Established (3+)' has nine closed deals, in two of the
-- five segments, and a target list ranked on a rate measured from nine deals
-- would look far more precise than it is. What does vary per jurisdiction is the
-- neighbourhood, so that is what target_priority sorts on.

with market as (

    select * from {{ ref('int_jurisdiction_market') }}
    where not is_live_customer

),

landed as (

    select
        region,
        percentile_cont(0.5) within group (order by first_arr::double precision) as median_landed_arr,
        count(*)                                                                 as landed_sample_size
    from {{ ref('fct_customer_acquisition') }}
    where first_arr > 0
    group by region

),

-- Measured win rates by segment and foothold state.
foothold as (

    select
        contract_type,
        win_rate_with_foothold,
        win_rate_without_foothold
    from {{ ref('fct_foothold') }}

),

-- An untouched jurisdiction has no contract type at all, so it cannot use a
-- segment rate. It gets the blended one instead, rebuilt from the underlying
-- counts rather than by averaging the five rates, which would weight a segment
-- of 314 deals the same as one of 1,153.
blended as (

    select
        sum(footholded_won)::numeric / nullif(sum(footholded_closed), 0)        as win_rate_with_foothold,
        sum(unfootholded_won)::numeric / nullif(sum(unfootholded_closed), 0)    as win_rate_without_foothold
    from {{ ref('fct_foothold') }}

),

priced as (

    select
        m.*,
        l.median_landed_arr,
        l.landed_sample_size,
        coalesce(
            case when m.has_foothold then f.win_rate_with_foothold
                 else f.win_rate_without_foothold end,
            case when m.has_foothold then b.win_rate_with_foothold
                 else b.win_rate_without_foothold end
        )                                                                       as expected_win_rate,
        case when m.contract_type is not null then 'segment and foothold'
             else 'blended and foothold' end                                    as win_rate_basis
    from market m
    left join landed l on l.region = m.region
    left join foothold f on f.contract_type = m.contract_type
    cross join blended b

)

select
    jurisdiction_id                                             as jurisdiction_key,
    jurisdiction_id,
    jurisdiction_name,
    region,
    state_code,
    market_status,

    -- Present only where the jurisdiction has been worked before. Null is the
    -- honest answer for the 1,600 untouched ones rather than a guessed segment.
    account_id,
    account_name,
    contract_type,
    segment,
    funding_source,
    tier,

    has_crm_presence,
    opportunities,
    won_opportunities,
    leads,
    first_lead_at,
    first_opportunity_at,

    neighbours,
    live_neighbour_customers,
    has_foothold,
    neighbourhood_penetration,
    case
        when live_neighbour_customers = 0 then 'None'
        when live_neighbour_customers <= 2 then 'Emerging (1-2)'
        else 'Established (3+)'
    end                                                         as foothold_strength,

    round(median_landed_arr::numeric, 0)                        as expected_landed_arr,
    round(expected_win_rate::numeric, 4)                        as expected_win_rate,
    -- Carried on every row so a ranking can be challenged on the evidence behind
    -- its win rate, exactly as pricing_basis does for white-space value.
    win_rate_basis,
    round((median_landed_arr * expected_win_rate)::numeric, 0)  as expected_value,

    -- The call order. Neighbourhood first because it is the only thing here
    -- measured on the individual jurisdiction, then value, then the fact that a
    -- worked jurisdiction has a name and a history attached and a cold one does
    -- not.
    row_number() over (
        order by
            live_neighbour_customers desc,
            median_landed_arr * expected_win_rate desc nulls last,
            has_crm_presence desc,
            jurisdiction_id
    )                                                           as target_priority,

    -- A lapsed customer is not a fresh prospect and should never sit in a
    -- cold-outreach list unmarked: it churned for a reason the win-back motion
    -- has to answer first.
    market_status = 'Lapsed'                                    as is_win_back,
    landed_sample_size >= 20                                    as is_reliable

from priced
