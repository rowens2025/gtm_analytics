-- The metric dictionary. One row per metric, joined on metric_key.
--
-- This is the model that makes "what does NRR actually mean here" answerable
-- without reading SQL: a plain-English definition for the executive, a technical
-- definition for the analyst, the formula, and — the part that stops most
-- arguments — explicit Includes and Excludes. Most metric disputes are not about
-- the formula, they are about what was in the denominator.
--
-- Curated metrics come from the seed and are version-controlled. Metrics created
-- at runtime through the MCP `define_custom_metric` tool land in
-- `gtm_marts.custom_metric_expressions`, which is written by the application and
-- deliberately NOT managed by dbt — otherwise every run would drop them. The
-- semantic layer unions the two and namespaces custom ones as `custom__*`, so a
-- governed metric is always distinguishable from an ad-hoc one.

select
    metric_key,
    metric_name,
    metric_family,
    plain_english_definition,
    technical_definition,
    formula,
    numerator_description,
    denominator_description,
    format_type,
    includes,
    excludes,
    grain,
    source_model,
    is_available,
    -- Why a number deserves less trust than its precision implies. Populated only
    -- where the inputs are modelling choices rather than measurements — which is
    -- exactly the set of metrics people quote most confidently.
    -- Two distinct notes, kept apart because they answer different questions.
    -- reliability_note: how much to trust the number.
    -- business_context: whether it is the right number to be looking at.
    nullif(reliability_note, '')                            as reliability_note,
    nullif(business_context, '')                            as business_context,
    false                                                   as is_custom,
    'curated'                                               as origin
from {{ ref('metric_definitions') }}
