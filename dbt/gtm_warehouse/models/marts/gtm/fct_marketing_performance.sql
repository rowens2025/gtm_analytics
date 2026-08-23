-- Grain: campaign x month.
--
-- Campaign spend against what it produced. Wins are credited on a first-touch
-- basis (see int_marketing_attribution), so the numbers here answer "which
-- campaigns create pipeline", not "which campaigns were nearest the finish line".
--
-- Note the lag: a campaign in month 1 produces a win in month 6, so ROI on a
-- recent campaign will always look terrible. `is_mature_enough_to_judge` marks
-- the campaigns old enough to have had a fair chance.

with attribution as (

    select * from {{ ref('int_marketing_attribution') }}

),

campaigns as (

    select * from {{ ref('stg_marketing__campaigns') }}

),

ad_spend as (

    select
        date_trunc('month', spend_date)::date                    as month_start,
        channel,
        sum(spend)                                              as channel_spend,
        sum(impressions)                                        as impressions,
        sum(clicks)                                             as clicks
    from {{ ref('stg_marketing__ad_spend_daily') }}
    group by date_trunc('month', spend_date)::date, channel

),

campaign_results as (

    select
        a.first_touch_campaign_id                               as campaign_id,
        date_trunc('month', a.lead_created_at)::date            as month_start,
        count(*)                                                as leads,
        count(*) filter (where a.opportunity_id is not null)    as opportunities,
        count(*) filter (where a.is_won)                        as wins,
        sum(a.opportunity_amount) filter (where a.is_won)       as won_amount,
        sum(a.opportunity_amount) filter (where a.opportunity_id is not null) as pipeline_amount,
        sum(a.attributed_marketing_cost)                        as attributed_cost
    from attribution a
    where a.first_touch_campaign_id is not null
    group by a.first_touch_campaign_id, date_trunc('month', a.lead_created_at)::date

)

select
    {{ dbt_utils.generate_surrogate_key(['r.campaign_id', 'r.month_start']) }} as marketing_performance_key,
    r.campaign_id                                               as campaign_key,
    r.campaign_id,
    c.campaign_name,
    c.channel,
    c.target_segment,
    c.start_date                                                as campaign_start_date,
    c.end_date                                                  as campaign_end_date,
    r.month_start                                               as month_key,
    r.month_start,

    c.spend                                                     as campaign_spend,
    r.attributed_cost,
    r.leads,
    r.opportunities,
    r.wins,
    coalesce(r.won_amount, 0)                                   as won_amount,
    coalesce(r.pipeline_amount, 0)                              as pipeline_amount,

    round((r.attributed_cost / nullif(r.leads, 0))::numeric, 2)         as cost_per_lead,
    round((r.attributed_cost / nullif(r.opportunities, 0))::numeric, 2) as cost_per_opportunity,
    round((r.attributed_cost / nullif(r.wins, 0))::numeric, 2)          as cost_per_win,
    round((coalesce(r.won_amount, 0) / nullif(r.attributed_cost, 0))::numeric, 2) as campaign_roi,

    round((r.opportunities::numeric / nullif(r.leads, 0)), 4)   as lead_to_opportunity,
    round((r.wins::numeric / nullif(r.leads, 0)), 4)            as lead_to_won,

    s.channel_spend,
    s.impressions,
    s.clicks,

    -- Long gov cycles mean a young campaign has not had a chance to convert.
    r.month_start <= ({{ analysis_end_date() }} - interval '9 months')::date
                                                                as is_mature_enough_to_judge

from campaign_results r
left join campaigns c on c.campaign_id = r.campaign_id
left join ad_spend s
       on s.month_start = r.month_start
      and s.channel     = c.channel
