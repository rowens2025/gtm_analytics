-- Grain: one row per opportunity.
--
-- The workhorse fact. Carries every dimension a deal can be sliced by, the
-- outcome flags, and the two population filters that keep win rate honest
-- (is_matured, is_conversion_measurable — see int_opportunity_enriched).

select
    o.opportunity_id                                        as opportunity_key,
    o.opportunity_id,

    -- Foreign keys.
    o.account_id                                            as account_key,
    o.rep_id                                                as rep_key,
    o.created_date                                          as created_date_key,
    o.close_date                                            as close_date_key,

    -- Descriptive.
    o.opportunity_name,
    o.stage_name,
    o.opportunity_type,
    o.procurement_type,
    o.lead_source,
    o.product_modules,
    o.fiscal_year,

    -- Agency attributes, as at close.
    o.account_name,
    o.contract_type,
    o.segment,
    o.region,
    o.funding_source,
    o.tier,
    o.jurisdiction_id,
    o.jurisdiction_name,
    o.state_code,

    -- Rep attributes.
    o.rep_name,
    o.team,

    -- Buying committee.
    o.stakeholder_count,
    o.has_champion,
    o.has_economic_buyer,
    o.has_full_buying_committee,

    -- Foothold, as at creation.
    o.neighbour_customer_count,
    o.has_foothold,
    o.foothold_strength,

    -- Dates.
    o.created_at,
    o.created_date,
    o.created_month,
    o.close_date,
    o.close_month,

    -- Measures.
    o.amount,
    o.sales_cycle_days,
    o.days_open,

    -- Outcome flags.
    o.is_won,
    o.is_closed,
    o.is_open,
    o.is_new_business,
    o.is_expansion,
    o.is_renewal,
    o.is_matured,
    o.is_conversion_measurable,
    o.has_attributable_lead,
    o.is_closed and not o.is_won                            as is_lost,

    -- Pre-aggregated numerators, so a BI tool can sum instead of filter-count.
    case when o.is_won then 1 else 0 end                    as won_count,
    case when o.is_closed and not o.is_won then 1 else 0 end as lost_count,
    case when o.is_open then 1 else 0 end                   as open_count,
    case when o.is_won then o.amount else 0 end             as won_amount,
    case when o.is_open then o.amount else 0 end            as open_amount

from {{ ref('int_opportunity_enriched') }} o
