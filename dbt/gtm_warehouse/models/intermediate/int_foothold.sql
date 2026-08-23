-- The foothold model: did we already have live customers next door?
--
-- Grain: one row per entity (a lead or an opportunity) with the date it was
-- measured on.
--
-- The hypothesis is that a lead converts better when neighbouring jurisdictions
-- are already live — references travel, procurement officers talk, and a
-- neighbouring contract is a proof point that survives a budget committee.
--
-- **Leads and opportunities are both measured, and that is not redundant.** A
-- lead's foothold has to be computed from the lead's own jurisdiction and
-- creation date, because most leads never become an opportunity. Inheriting the
-- flag from a converted opportunity would mean the footholded population
-- contained only leads that converted — and every upstream funnel rate
-- (lead->MQL, MQL->SQL) would come out at exactly 100% for footholded leads,
-- which is an artefact, not a finding.
--
-- The count is strictly **time-aware**: a neighbour only counts if it was live
-- on the day being measured. A deal won in month 14 has no bearing on a lead
-- created in month 3. Written against the current customer list instead of the
-- live-on-that-date window, the measured uplift would be pure hindsight.

with accounts as (

    select * from {{ ref('stg_salesforce__accounts') }}

),

adjacency as (

    select * from {{ ref('stg_geo__jurisdiction_adjacency') }}

),

customer_windows as (

    select * from {{ ref('int_customer_windows') }}

),

-- Both populations, reduced to (what, whose jurisdiction, as of when).
entities as (

    select
        'opportunity'                                       as entity_type,
        o.opportunity_id                                    as entity_id,
        o.account_id,
        o.created_at::date                                  as measured_on
    from {{ ref('stg_salesforce__opportunities') }} o

    union all

    select
        'lead'                                              as entity_type,
        l.lead_id                                           as entity_id,
        l.account_id,
        l.created_at::date                                  as measured_on
    from {{ ref('stg_marketing__leads') }} l
    where l.created_at is not null

),

entity_geo as (

    select
        e.entity_type,
        e.entity_id,
        e.account_id,
        e.measured_on,
        a.jurisdiction_id,
        a.contract_type,
        a.region
    from entities e
    join accounts a using (account_id)
    where a.jurisdiction_id is not null

),

neighbour_customers as (

    select
        eg.entity_type,
        eg.entity_id,
        count(distinct na.account_id)                       as neighbour_customer_count
    from entity_geo eg
    join adjacency adj
      on adj.jurisdiction_id = eg.jurisdiction_id
    join accounts na
      on na.jurisdiction_id = adj.neighbor_jurisdiction_id
     and na.account_id <> eg.account_id
    join customer_windows cw
      on cw.account_id = na.account_id
     -- live on the day measured, not merely a customer eventually
     and cw.first_live_date <= eg.measured_on
     and cw.live_through     > eg.measured_on
    group by eg.entity_type, eg.entity_id

)

select
    eg.entity_type,
    eg.entity_id,
    eg.account_id,
    eg.jurisdiction_id,
    eg.contract_type,
    eg.region,
    eg.measured_on,
    coalesce(nc.neighbour_customer_count, 0)                as neighbour_customer_count,
    coalesce(nc.neighbour_customer_count, 0) > 0            as has_foothold,
    case
        when coalesce(nc.neighbour_customer_count, 0) = 0 then 'None'
        when nc.neighbour_customer_count <= 2             then 'Emerging (1-2)'
        else 'Established (3+)'
    end                                                     as foothold_strength
from entity_geo eg
left join neighbour_customers nc
       on nc.entity_type = eg.entity_type
      and nc.entity_id   = eg.entity_id
