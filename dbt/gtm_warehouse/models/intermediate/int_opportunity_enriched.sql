-- The wide opportunity model: deal x agency x rep x quota x buying committee x
-- foothold. Almost every gold model reads from here.
--
-- Two things worth calling out:
--
--  * Account attributes are joined **as of the opportunity's close date** from
--    the Type-2 history, not from the current account record. An agency that was
--    Tier 3 and grant-funded when the deal closed and is Tier 1 budget-funded
--    today should be reported as it was — otherwise every historical cut silently
--    restates itself each time an attribute changes.
--
--  * `is_matured` marks deals old enough for their outcome to be known. Losses
--    exit the funnel early while wins take the full cycle, so any win rate that
--    includes freshly created deals is biased downward. Conversion models filter
--    on this; pipeline models deliberately do not.

with opportunities as (

    select * from {{ ref('stg_salesforce__opportunities') }}

),

accounts as (

    select * from {{ ref('stg_salesforce__accounts') }}

),

account_history as (

    select * from {{ ref('int_account_scd') }}

),

reps as (

    select * from {{ ref('stg_salesforce__users') }}

),

jurisdictions as (

    select * from {{ ref('stg_geo__jurisdictions') }}

),

contact_roles as (

    select * from {{ ref('int_contact_roles') }}

),

foothold as (

    select * from {{ ref('int_foothold') }}
    where entity_type = 'opportunity'

),

leads as (

    select
        converted_opportunity_id                                    as opportunity_id,
        min(created_at)                                             as lead_created_at,
        min(mql_at)                                                 as lead_mql_at,
        min(sql_at)                                                 as lead_sql_at
    from {{ ref('stg_marketing__leads') }}
    where converted_opportunity_id is not null
    group by converted_opportunity_id

),

-- Segment-level typical cycle, used to decide what "matured" means per segment
-- rather than applying one global number to a 120-day motion and a 210-day one.
segment_cycle as (

    select
        a.contract_type,
        percentile_cont(0.75) within group (
            order by (o.close_date - o.created_at::date)
        )                                                           as p75_cycle_days
    from opportunities o
    join accounts a using (account_id)
    where o.is_closed
      and o.close_date is not null
      and o.close_date >= o.created_at::date
    group by a.contract_type

)

select
    o.opportunity_id,
    o.account_id,
    o.owner_id                                                      as rep_id,
    o.opportunity_name,
    o.stage_name,
    o.amount,
    o.opportunity_type,
    o.lead_source,
    o.procurement_type,
    o.product_modules,
    o.created_at,
    o.created_at::date                                              as created_date,
    o.close_date,
    o.is_won,
    o.is_closed,
    not o.is_closed                                                 as is_open,

    -- Agency, as it was when the deal closed.
    a.account_name,
    a.contract_type,
    a.region,
    a.jurisdiction_id,
    j.jurisdiction_name,
    j.state_code,
    coalesce(h.segment, a.segment)                                  as segment,
    coalesce(h.funding_source, a.funding_source)                    as funding_source,
    coalesce(h.tier, a.tier)                                        as tier,

    -- Rep and team.
    r.rep_name,
    r.team,
    r.region                                                        as rep_region,

    -- Buying committee.
    coalesce(cr.stakeholder_count, 0)                               as stakeholder_count,
    coalesce(cr.has_champion, false)                                as has_champion,
    coalesce(cr.has_economic_buyer, false)                          as has_economic_buyer,
    coalesce(cr.has_full_buying_committee, false)                   as has_full_buying_committee,

    -- Foothold, measured at creation.
    coalesce(f.neighbour_customer_count, 0)                         as neighbour_customer_count,
    coalesce(f.has_foothold, false)                                 as has_foothold,
    coalesce(f.foothold_strength, 'None')                           as foothold_strength,

    -- Funnel timestamps carried down from the lead, so source-level conversion
    -- can be measured end to end rather than only from opportunity creation.
    l.lead_created_at,
    l.lead_mql_at,
    l.lead_sql_at,
    l.opportunity_id is not null                                    as has_attributable_lead,

    -- Derived measures.
    case when o.is_closed and o.close_date is not null
         then (o.close_date - o.created_at::date) end               as sales_cycle_days,
    case when not o.is_closed
         then ({{ analysis_end_date() }} - o.created_at::date) end   as days_open,
    o.opportunity_type = 'Expansion'                                as is_expansion,
    o.opportunity_type = 'New Business'                             as is_new_business,
    o.opportunity_type = 'Renewal'                                  as is_renewal,

    -- Old enough for the outcome to be known.
    o.created_at::date <= {{ analysis_end_date() }}
        - (coalesce(sc.p75_cycle_days, 180) * {{ var('maturity_multiplier') }})::int
                                                                    as is_matured,

    -- Is this deal eligible to be counted in a *conversion* rate?
    --
    -- Three populations get excluded, and each one silently corrupts win rates
    -- if it is left in:
    --
    --  * The installed base the window opens with. Those agencies were won
    --    before the marketing platform's retention window, so the CRM has the
    --    deal but no lead. They are 100% won by definition — leaving them in
    --    lifts the no-foothold win rate by ~6 points (they predate anyone being
    --    live next door) and erases the foothold uplift entirely.
    --  * Expansion and renewal deals, which never ran the acquisition funnel.
    --  * Deals too recent to have resolved (see is_matured).
    --
    -- Pipeline and bookings models deliberately do NOT apply this filter — a
    -- renewal is real revenue. It is conversion measurement, and only conversion
    -- measurement, that needs a population which actually ran the funnel.
    (l.opportunity_id is not null)
        and o.opportunity_type = 'New Business'
        and o.created_at::date <= {{ analysis_end_date() }}
            - (coalesce(sc.p75_cycle_days, 180) * {{ var('maturity_multiplier') }})::int
                                                                    as is_conversion_measurable,

    date_trunc('month', o.created_at)::date                         as created_month,
    date_trunc('month', o.close_date)::date                         as close_month,
    o.fiscal_year

from opportunities o
left join accounts a       using (account_id)
left join jurisdictions j  on j.jurisdiction_id = a.jurisdiction_id
left join reps r           on r.rep_id = o.owner_id
left join contact_roles cr on cr.opportunity_id = o.opportunity_id
left join foothold f       on f.entity_id = o.opportunity_id
left join leads l          on l.opportunity_id = o.opportunity_id
left join segment_cycle sc on sc.contract_type = a.contract_type
left join account_history h
       on h.account_id = o.account_id
      and coalesce(o.close_date, o.created_at::date) between h.valid_from
                                                        and coalesce(h.valid_to, date '9999-12-31')
