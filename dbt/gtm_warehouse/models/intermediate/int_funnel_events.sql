-- The funnel spine: one row per lead, carrying the lead source all the way
-- through to the won deal.
--
-- This is the join the whole marketing story hangs on. Conversion has to be
-- measured on one spine, not by counting leads in one model and wins in another
-- — otherwise Lead->MQL and Opp->Won are computed over different populations
-- and the stage percentages stop multiplying out to the overall rate.
--
-- Leads that never converted stay in the table with null opportunity fields:
-- they are the denominator, and dropping them is the most common way funnel
-- conversion gets quietly overstated.

with leads as (

    select * from {{ ref('stg_marketing__leads') }}

),

opportunities as (

    select * from {{ ref('int_opportunity_enriched') }}

),

accounts as (

    select * from {{ ref('stg_salesforce__accounts') }}

),

-- Foothold measured on the LEAD, at the moment it arrived. Using the converted
-- opportunity's flag here would restrict the footholded population to leads that
-- converted, forcing every upstream conversion rate to 100%.
lead_foothold as (

    select entity_id as lead_id, has_foothold, foothold_strength, neighbour_customer_count
    from {{ ref('int_foothold') }}
    where entity_type = 'lead'

)

select
    l.lead_id,
    l.email,
    l.lead_source,
    l.lead_status,
    l.account_id,
    l.jurisdiction_id,
    coalesce(a.contract_type, l.contract_type)                  as contract_type,
    a.region,
    a.funding_source,
    a.segment,

    l.created_at                                                as lead_created_at,
    l.mql_at,
    l.sql_at,
    o.created_at                                                as opportunity_created_at,
    o.close_date,

    date_trunc('month', l.created_at)::date                     as lead_month,

    l.converted_opportunity_id                                  as opportunity_id,
    o.amount                                                    as opportunity_amount,
    o.is_won,
    o.is_closed,
    coalesce(lf.has_foothold, false)                            as has_foothold,
    coalesce(lf.foothold_strength, 'None')                      as foothold_strength,
    coalesce(lf.neighbour_customer_count, 0)                    as neighbour_customer_count,
    o.rep_id,

    -- Funnel stage flags. Each is cumulative: reaching SQL implies reaching MQL.
    true                                                        as reached_lead,
    l.mql_at is not null                                        as reached_mql,
    l.sql_at is not null                                        as reached_sql,
    l.converted_opportunity_id is not null                      as reached_opportunity,
    coalesce(o.is_won, false)                                   as reached_won,

    -- The furthest point this lead got, for a single-column funnel breakdown.
    case
        when coalesce(o.is_won, false)              then 'Won'
        when l.converted_opportunity_id is not null then 'Opportunity'
        when l.sql_at is not null                   then 'SQL'
        when l.mql_at is not null                   then 'MQL'
        else 'Lead'
    end                                                         as furthest_stage,

    -- Velocity between steps, in days.
    extract(epoch from (l.mql_at - l.created_at)) / 86400.0     as days_lead_to_mql,
    extract(epoch from (l.sql_at - l.mql_at))     / 86400.0     as days_mql_to_sql,
    extract(epoch from (o.created_at - l.sql_at)) / 86400.0     as days_sql_to_opportunity,
    (o.close_date - o.created_at::date)                         as days_opportunity_to_close,

    o.is_matured

from leads l
left join opportunities o  on o.opportunity_id = l.converted_opportunity_id
left join accounts a       on a.account_id = l.account_id
left join lead_foothold lf on lf.lead_id = l.lead_id
