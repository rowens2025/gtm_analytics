-- Agency -> jurisdiction -> region rollup, plus the local-market context that
-- makes land-and-expand measurable: how many agencies sit in a jurisdiction's
-- neighbourhood, and how many of those we have already won.

with accounts as (

    select * from {{ ref('stg_salesforce__accounts') }}

),

jurisdictions as (

    select * from {{ ref('stg_geo__jurisdictions') }}

),

adjacency as (

    select * from {{ ref('stg_geo__jurisdiction_adjacency') }}

),

customers as (

    select * from {{ ref('int_customer_windows') }}

),

neighbourhood as (

    select
        adj.jurisdiction_id,
        count(distinct na.account_id)                                   as neighbouring_agencies,
        count(distinct case when c.account_id is not null then na.account_id end) as neighbouring_customers
    from adjacency adj
    join accounts na on na.jurisdiction_id = adj.neighbor_jurisdiction_id
    left join customers c on c.account_id = na.account_id
    group by adj.jurisdiction_id

)

select
    a.account_id,
    a.account_name,
    a.jurisdiction_id,
    j.jurisdiction_name,
    j.state_code,
    a.region,
    a.parent_region_id,
    a.contract_type,
    a.segment,
    coalesce(n.neighbouring_agencies, 0)                                as neighbouring_agencies,
    coalesce(n.neighbouring_customers, 0)                               as neighbouring_customers,
    round(
        coalesce(n.neighbouring_customers, 0)::numeric
        / nullif(n.neighbouring_agencies, 0), 3
    )                                                                   as neighbourhood_penetration,
    c.account_id is not null                                            as is_customer,
    c.is_active_customer,
    c.first_live_date
from accounts a
left join jurisdictions j on j.jurisdiction_id = a.jurisdiction_id
left join neighbourhood n on n.jurisdiction_id = a.jurisdiction_id
left join customers c     on c.account_id = a.account_id
