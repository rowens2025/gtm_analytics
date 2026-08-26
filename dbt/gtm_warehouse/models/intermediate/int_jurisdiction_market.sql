-- Grain: one row per jurisdiction in the universe, customer or not.
--
-- The outside half of market sizing, and the counterpart to
-- int_module_whitespace. That model asks how much more the agencies we already
-- bill could pay us; this one asks how many agencies there are at all, how far
-- into them we have got, and which of the rest are worth a call.
--
-- **The universe is the jurisdiction file, and it carries no size at all.** Each
-- row is an id, a name, a region and a state code, so nothing here can weight a
-- jurisdiction by population, budget or headcount. Every jurisdiction is one
-- slot. That is a real limitation rather than a modelling choice, and it is why
-- the value estimates downstream are stated per jurisdiction and never as a
-- population-weighted TAM, which the data cannot support.
--
-- A live customer is one with ARR at the latest month boundary, exactly as
-- int_module_whitespace and fct_arr_snapshot define it, and deliberately not
-- int_customer_windows.is_active_customer. The two disagree by eighteen
-- agencies today: the date-based flag counts anyone without an end date, which
-- includes agencies that signed part-way through the current month and are not
-- yet billing at its boundary. Penetration measured on one definition and value
-- measured on the other is how a market model quietly stops reconciling to the
-- revenue it claims to be capturing.

with jurisdictions as (

    select * from {{ ref('stg_geo__jurisdictions') }}

),

adjacency as (

    select * from {{ ref('stg_geo__jurisdiction_adjacency') }}

),

accounts as (

    select * from {{ ref('stg_salesforce__accounts') }}
    where jurisdiction_id is not null

),

latest_month as (

    select max(month_start) as month_start
    from {{ ref('int_account_arr_monthly') }}

),

-- Billing at the boundary. Same definition as the white-space models, so the
-- two market halves count the same customers.
live_accounts as (

    select
        m.account_id,
        a.jurisdiction_id,
        m.arr
    from {{ ref('int_account_arr_monthly') }} m
    join accounts a on a.account_id = m.account_id
    where m.month_start = (select month_start from latest_month)
      and m.arr > 0

),

-- Ever billed, which is what "we won this jurisdiction at some point" means.
-- Read from the line items rather than from account_type, because a CRM type
-- field is a label someone maintains and billing is a fact.
billed_ever as (

    select distinct account_id
    from {{ ref('stg_billing__subscription_line_items') }}

),

opportunity_stats as (

    select
        a.jurisdiction_id,
        count(*)                                    as opportunities,
        count(*) filter (where o.is_won)            as won_opportunities,
        min(o.created_at)                           as first_opportunity_at
    from {{ ref('stg_salesforce__opportunities') }} o
    join accounts a on a.account_id = o.account_id
    group by a.jurisdiction_id

),

lead_stats as (

    select
        jurisdiction_id,
        count(*)                                    as leads,
        min(created_at)                             as first_lead_at
    from {{ ref('stg_marketing__leads') }}
    where jurisdiction_id is not null
    group by jurisdiction_id

),

-- One account per jurisdiction is what the CRM holds today, but nothing
-- enforces it, so this rolls up rather than assuming. Where a jurisdiction ever
-- held two, the live one describes it.
account_rollup as (

    select distinct on (a.jurisdiction_id)
        a.jurisdiction_id,
        a.account_id,
        a.account_name,
        a.contract_type,
        a.segment,
        a.funding_source,
        a.tier,
        a.created_at                                as account_created_at,
        l.account_id is not null                    as is_live_customer,
        coalesce(l.arr, 0)                          as current_arr,
        b.account_id is not null                    as has_ever_billed
    from accounts a
    left join live_accounts l on l.account_id = a.account_id
    left join billed_ever b   on b.account_id = a.account_id
    order by a.jurisdiction_id, (l.account_id is not null) desc, l.arr desc nulls last

),

account_counts as (

    select jurisdiction_id, count(*) as accounts_in_jurisdiction
    from accounts
    group by jurisdiction_id

),

-- The neighbourhood, over the whole universe rather than over the customer
-- list: a jurisdiction with five neighbours of which two are live is a warmer
-- call than one with five of which none are, and only the full graph can say so.
neighbourhood as (

    select
        adj.jurisdiction_id,
        count(*)                                                as neighbours,
        count(l.account_id)                                     as live_neighbour_customers
    from adjacency adj
    left join live_accounts l on l.jurisdiction_id = adj.neighbor_jurisdiction_id
    group by adj.jurisdiction_id

)

select
    j.jurisdiction_id,
    j.jurisdiction_name,
    j.region,
    j.state_code,

    ar.account_id,
    ar.account_name,
    ar.contract_type,
    ar.segment,
    ar.funding_source,
    ar.tier,
    ar.account_created_at,
    coalesce(ac.accounts_in_jurisdiction, 0)                    as accounts_in_jurisdiction,

    coalesce(ar.is_live_customer, false)                        as is_live_customer,
    coalesce(ar.has_ever_billed, false)                         as has_ever_billed,
    ar.account_id is not null                                   as has_crm_presence,
    coalesce(ar.current_arr, 0)                                 as current_arr,

    coalesce(os.opportunities, 0)                               as opportunities,
    coalesce(os.won_opportunities, 0)                           as won_opportunities,
    os.first_opportunity_at,
    coalesce(ls.leads, 0)                                       as leads,
    ls.first_lead_at,

    coalesce(nb.neighbours, 0)                                  as neighbours,
    coalesce(nb.live_neighbour_customers, 0)                    as live_neighbour_customers,
    coalesce(nb.live_neighbour_customers, 0) > 0                as has_foothold,
    round(
        coalesce(nb.live_neighbour_customers, 0)::numeric
        / nullif(nb.neighbours, 0), 3
    )                                                           as neighbourhood_penetration,

    -- The ladder every market number here is cut by. Ordered by how far the
    -- jurisdiction got, so a lapsed customer is never counted as untouched
    -- ground: winning it back is a different motion from opening it.
    case
        when coalesce(ar.is_live_customer, false)   then 'Customer'
        when coalesce(ar.has_ever_billed, false)    then 'Lapsed'
        when ar.account_id is not null              then 'Engaged'
        else 'Untouched'
    end                                                         as market_status

from jurisdictions j
left join account_rollup ar on ar.jurisdiction_id = j.jurisdiction_id
left join account_counts ac on ac.jurisdiction_id = j.jurisdiction_id
left join opportunity_stats os on os.jurisdiction_id = j.jurisdiction_id
left join lead_stats ls on ls.jurisdiction_id = j.jurisdiction_id
left join neighbourhood nb on nb.jurisdiction_id = j.jurisdiction_id
