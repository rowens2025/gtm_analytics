-- Grain: lead cohort month x contract type x foothold x lead source.
--
-- The Lead -> MQL -> SQL -> Opportunity -> Won funnel, cohorted by when the lead
-- *arrived* rather than by when each step happened. Cohorting matters: a funnel
-- reported by event month mixes this month's leads with last quarter's wins and
-- the conversion percentages stop meaning anything.
--
-- Counts are cumulative by construction (reaching SQL implies reaching MQL), so
-- each stage divides cleanly into the one before it.

with funnel as (

    select * from {{ ref('int_funnel_events') }}

)

select
    {{ dbt_utils.generate_surrogate_key([
        'lead_month', 'contract_type', 'coalesce(has_foothold, false)',
        'lead_source', 'region', 'funding_source'
    ]) }}                                                       as funnel_key,

    lead_month                                                  as month_key,
    lead_month,
    contract_type,
    coalesce(has_foothold, false)                               as has_foothold,
    lead_source,
    region,
    funding_source,

    count(*)                                                    as leads,
    count(*) filter (where reached_mql)                         as mqls,
    count(*) filter (where reached_sql)                         as sqls,
    count(*) filter (where reached_opportunity)                 as opportunities,
    count(*) filter (where reached_won)                         as wins,

    round((count(*) filter (where reached_mql))::numeric
          / nullif(count(*), 0), 4)                             as lead_to_mql,
    round((count(*) filter (where reached_sql))::numeric
          / nullif(count(*) filter (where reached_mql), 0), 4)  as mql_to_sql,
    round((count(*) filter (where reached_opportunity))::numeric
          / nullif(count(*) filter (where reached_sql), 0), 4)  as sql_to_opportunity,
    round((count(*) filter (where reached_won))::numeric
          / nullif(count(*) filter (where reached_sql), 0), 4)  as sql_to_won,
    round((count(*) filter (where reached_won))::numeric
          / nullif(count(*) filter (where reached_opportunity), 0), 4) as opportunity_to_won,
    round((count(*) filter (where reached_won))::numeric
          / nullif(count(*), 0), 4)                             as lead_to_won,

    sum(opportunity_amount) filter (where reached_won)          as won_amount,
    sum(opportunity_amount) filter (where reached_opportunity)  as pipeline_amount,

    avg(days_lead_to_mql)                                       as avg_days_lead_to_mql,
    avg(days_mql_to_sql)                                        as avg_days_mql_to_sql,
    avg(days_sql_to_opportunity)                                as avg_days_sql_to_opportunity,
    avg(days_opportunity_to_close) filter (where reached_won)   as avg_days_to_close,

    count(*)                                                    as sample_size

from funnel
where contract_type is not null
group by lead_month, contract_type, coalesce(has_foothold, false), lead_source, region, funding_source
