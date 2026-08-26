-- Grain: paying account x catalogue module x month.
--
-- White space: the modules an agency could buy and has not. This is the cheapest
-- honest slice of market sizing in the whole warehouse, because it needs no
-- third-party market data at all - the universe is the product catalogue, the
-- buyers are already customers, and both are already modelled.
--
-- **Monthly rather than as-of-today, because the interesting question is not how
-- much is left but how fast it is going.** A single snapshot can size the
-- opportunity; only a series can say whether the installed base is being worked
-- or admired. Capture velocity, months to saturation and the whole notion of a
-- capture meter all need the same number at two points in time.
--
-- What a white-space module is worth is the entire question, and list price is
-- the wrong answer. Nothing here is sold at list: a won deal's ACV is split
-- across the modules it included, and a module added later is priced off the
-- account's existing ARR. So the same Analytics add-on carries ~$29k of list
-- price and is billed at wildly different amounts to a Municipal agency and a
-- Military one - across the current base, list understates the total by ~40%.
--
-- The default basis is therefore what comparable agencies actually paid **that
-- month**: the median realised annual amount for that module among owners of the
-- same contract type. Pricing history at today's rates would let this year's
-- price levels rewrite last year's opportunity. List price is still carried
-- alongside, the same way fct_sales_expense carries same-period CAC beside the
-- lagged one - available for comparison, deliberately not the default.
--
-- Thin cells fall back rather than fabricate: fewer than five paying owners in
-- the segment and the basis widens to all customers that month, and with no
-- owners anywhere it falls back to list, flagged in pricing_basis so a number
-- resting on the price book is never mistaken for one resting on evidence.

with months as (

    select distinct month_start
    from {{ ref('int_account_arr_monthly') }}

),

catalogue as (

    select * from {{ ref('stg_billing__products') }}

),

accounts as (

    select * from {{ ref('stg_salesforce__accounts') }}

),

-- Who was actually billing at each month boundary. White space on a churned logo
-- is a win-back, a different motion with a different conversion rate, and folding
-- it in would quietly inflate the number.
--
-- The boundary is why this reads ARR rather than the is_active_customer flag on
-- int_customer_windows. That flag is date-based - live *today* - while ownership
-- here is measured at the month start, so an agency that signed on the 6th came
-- through as a customer holding none of the five modules and contributed a full
-- catalogue of white space it had in fact just bought. Eighteen mid-August
-- signings were worth about $4M of phantom opportunity that way. Taking the
-- population from the same boundary that prices it makes the two definitions of
-- "now" agree by construction, and makes this reconcile to fct_arr_snapshot
-- rather than merely resemble it.
live_accounts as (

    select
        account_id,
        month_start
    from {{ ref('int_account_arr_monthly') }}
    where arr > 0

),

owned as (

    select
        m.month_start,
        li.account_id,
        li.product_code,
        sum(li.annual_amount)   as module_arr,
        sum(li.seats)           as seats
    from months m
    join {{ ref('stg_billing__subscription_line_items') }} li
      on li.effective_date <= m.month_start
     and (li.end_date is null or li.end_date > m.month_start)
    group by m.month_start, li.account_id, li.product_code

),

-- What this module cost an agency like yours, in that month, and how many data
-- points that is standing on.
peer_price_by_type as (

    select
        o.month_start,
        a.contract_type,
        o.product_code,
        percentile_cont(0.5) within group (order by o.module_arr::double precision) as peer_median_arr,
        count(*)                                                                    as peer_sample_size
    from owned o
    join live_accounts l
      on l.account_id = o.account_id and l.month_start = o.month_start
    join accounts a on a.account_id = o.account_id
    group by o.month_start, a.contract_type, o.product_code

),

peer_price_overall as (

    select
        o.month_start,
        o.product_code,
        percentile_cont(0.5) within group (order by o.module_arr::double precision) as market_median_arr,
        count(*)                                                                    as market_sample_size
    from owned o
    join live_accounts l
      on l.account_id = o.account_id and l.month_start = o.month_start
    group by o.month_start, o.product_code

),

grid as (

    select
        l.month_start,
        l.account_id,
        a.contract_type,
        c.product_code,
        c.product_name,
        c.is_addon,
        c.list_price_monthly * 12   as list_price_annual
    from live_accounts l
    join accounts a on a.account_id = l.account_id
    cross join catalogue c

),

joined as (

    select
        g.*,
        o.account_id is not null                     as is_owned,
        o.module_arr,
        o.seats,
        pt.peer_median_arr,
        coalesce(pt.peer_sample_size, 0)             as peer_sample_size,
        po.market_median_arr,
        coalesce(po.market_sample_size, 0)           as market_sample_size
    from grid g
    left join owned o
      on o.account_id = g.account_id
     and o.product_code = g.product_code
     and o.month_start = g.month_start
    left join peer_price_by_type pt
      on pt.contract_type = g.contract_type
     and pt.product_code = g.product_code
     and pt.month_start = g.month_start
    left join peer_price_overall po
      on po.product_code = g.product_code
     and po.month_start = g.month_start

),

priced as (

    select
        *,
        case
            when peer_sample_size >= 5   then 'segment peers'
            when market_sample_size >= 5 then 'all customers'
            else 'list price'
        end                                                     as pricing_basis,
        case
            when peer_sample_size >= 5   then peer_median_arr
            when market_sample_size >= 5 then market_median_arr
            else list_price_annual::double precision
        end                                                     as basis_annual_value
    from joined

),

sequenced as (

    select
        *,
        -- Was this agency holding this module a month ago, and was it even a
        -- customer then? The two nulls mean different things, and the distinction
        -- is the whole basis of capture velocity: a module arriving with a brand
        -- new logo is not white space being converted, it is land. Only a module
        -- appearing inside an agency that was already paying counts as capture.
        lag(is_owned) over w                                    as was_owned_prior_month,
        lag(month_start) over w                                 as prior_month_present
    from priced
    window w as (partition by account_id, product_code order by month_start)

)

select
    account_id || '-' || product_code || '-'
        || to_char(month_start, 'YYYYMM')                       as whitespace_key,
    month_start,
    account_id,
    contract_type,
    product_code,
    product_name,
    is_addon,
    is_owned,

    list_price_annual,
    round(basis_annual_value::numeric, 0)                       as basis_annual_value,
    pricing_basis,
    peer_sample_size,

    -- Owned rows carry zero white space rather than being dropped: the attach
    -- rate needs the denominator and the module count needs the numerator.
    case when is_owned then 0
         else round(basis_annual_value::numeric, 0) end         as whitespace_value,
    case when is_owned then 0
         else list_price_annual end                             as whitespace_value_at_list,

    -- Newly captured this month: owned now, not owned last month, and the agency
    -- was already paying last month. That last condition is what keeps new logos
    -- out of a number meant to measure cross-sell.
    is_owned
        and prior_month_present is not null
        and not coalesce(was_owned_prior_month, false)          as is_newly_attached,

    -- What they pay for it today, where they have it. Deliberately unrounded:
    -- this has to tie to fct_arr_snapshot to the cent, and rounding a thousand
    -- owned rows to whole dollars put the two several dollars apart. White-space
    -- values are modelled estimates and round happily; realised ARR does not.
    coalesce(module_arr, 0)                                     as current_module_arr,
    coalesce(seats, 0)                                          as current_seats

from sequenced
