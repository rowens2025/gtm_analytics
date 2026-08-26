-- Grain: one row per active customer per catalogue module.
--
-- The installed base's unsold surface area, priced. Every agency that pays us
-- something appears once for each module, whether they own it or not, so this
-- one table answers both halves of the land-and-expand question: what is already
-- attached, and what is still available.
--
-- This is deliberately the *first* market-sizing model in the warehouse, and the
-- only one that needs no data the company does not already own. Sizing the
-- outside market means buying a jurisdiction file and matching it to CRM
-- accounts; sizing the inside market means joining two tables that are already
-- here. It is also the half of TAM that converts best — an expansion into a live
-- account skips procurement almost entirely, which is why the generator sells
-- them sole-source.
--
-- Value is what comparable agencies actually pay, not list. See
-- int_module_whitespace for why that distinction carries most of the number.

-- The snapshot grain is deliberate. int_module_whitespace carries every month so
-- capture velocity can be measured, but this table is the working list - who to
-- call and what to sell them - and a target list wants one row per opportunity,
-- not one per opportunity per month. The series lives in fct_market_capture.
with whitespace as (

    select * from {{ ref('int_module_whitespace') }}
    where month_start = (select max(month_start) from {{ ref('int_module_whitespace') }})

),

accounts as (

    select
        account_id,
        account_name,
        segment,
        region,
        tier,
        funding_source,
        current_arr,
        current_health_score,
        current_health_band,
        tenure_days
    from {{ ref('dim_accounts') }}

),

per_account as (

    select
        account_id,
        sum(whitespace_value)                       as account_whitespace_value,
        count(*) filter (where not is_owned)        as account_modules_available
    from whitespace
    group by account_id

)

select
    w.whitespace_key,
    w.account_id                                                as account_key,
    w.account_id,
    a.account_name,
    w.contract_type,
    a.segment,
    a.region,
    a.tier,
    a.funding_source,

    w.product_code                                              as product_key,
    w.product_code,
    w.product_name,
    w.is_addon,
    w.is_owned,

    w.current_module_arr,
    w.current_seats,

    w.whitespace_value,
    w.whitespace_value_at_list,
    w.list_price_annual,
    w.basis_annual_value,
    -- Carried on every row so a white-space number can always be challenged on
    -- the evidence behind its price rather than only on its size.
    w.pricing_basis,
    w.peer_sample_size,

    -- Account context, so the list is sortable into something a CSM can work.
    a.current_arr                                               as account_current_arr,
    a.current_health_score                                      as account_health_score,
    a.current_health_band                                       as account_health_band,
    a.tenure_days                                               as account_tenure_days,
    pa.account_whitespace_value,
    pa.account_modules_available,

    -- Headroom is the ratio that actually travels: a $40k opportunity inside a
    -- $90k agency is a different conversation from the same $40k inside a $600k
    -- one, and the absolute number alone hides which is which.
    round(
        (pa.account_whitespace_value / nullif(a.current_arr, 0))::numeric, 3
    )                                                           as account_headroom_ratio

from whitespace w
left join accounts a    on a.account_id = w.account_id
left join per_account pa on pa.account_id = w.account_id
