-- Grain: one row per catalogue module (optionally read by contract type via
-- fct_module_whitespace, which keeps the account detail).
--
-- Which modules the installed base has taken and which it has not, with the
-- unsold remainder priced. The attach rate is the number that decides where an
-- expansion motion should point: a module at 20% attach with a large remainder
-- is a campaign, a module at 85% attach is nearly finished and the effort is
-- better spent elsewhere.

with whitespace as (

    -- Current month only: this is the "where should the expansion motion point
    -- right now" read. The trend behind it is fct_market_capture.
    select * from {{ ref('int_module_whitespace') }}
    where month_start = (select max(month_start) from {{ ref('int_module_whitespace') }})

),

by_module as (

    select
        product_code,
        product_name,
        is_addon,
        count(*)                                        as eligible_accounts,
        count(*) filter (where is_owned)                as accounts_attached,
        count(*) filter (where not is_owned)            as accounts_available,
        sum(current_module_arr)                         as current_arr,
        sum(whitespace_value)                           as whitespace_value,
        sum(whitespace_value_at_list)                   as whitespace_value_at_list,
        max(list_price_annual)                          as list_price_annual,
        count(distinct pricing_basis)                   as pricing_bases_used,
        min(peer_sample_size) filter (where not is_owned) as thinnest_peer_sample
    from whitespace
    group by product_code, product_name, is_addon

)

select
    product_code                                        as product_key,
    product_code,
    product_name,
    is_addon,
    case when is_addon then 'Add-on' else 'Core' end     as product_tier,

    eligible_accounts,
    accounts_attached,
    accounts_available,
    round((accounts_attached::numeric / nullif(eligible_accounts, 0)), 4) as attach_rate,

    current_arr,
    whitespace_value,
    whitespace_value_at_list,
    list_price_annual,

    -- What the naive valuation would have told you. Kept beside the real number
    -- because the gap between them is itself the finding: where list price sits
    -- far below what agencies actually pay, sizing at list hides the opportunity.
    whitespace_value - whitespace_value_at_list          as valuation_gap_vs_list,

    -- Average realised price of an unsold unit, which is the figure a quota
    -- conversation ends up needing.
    round(
        (whitespace_value / nullif(accounts_available, 0))::numeric, 0
    )                                                   as avg_whitespace_value_per_account,

    thinnest_peer_sample,
    -- A module every agency already owns has nothing left to price, so there is
    -- no thin cell to warn about. Reading the null as "unreliable" would put a
    -- warning on the one module that is fully sold.
    accounts_available = 0 or thinnest_peer_sample >= 5 as is_reliable

from by_module
