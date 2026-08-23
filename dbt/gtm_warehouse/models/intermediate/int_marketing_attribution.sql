-- Campaign attribution and lead-level cost.
--
-- **Attribution choice, stated explicitly:** first touch is the default used for
-- CAC and cost-per-lead. In a procurement-driven motion the campaign that first
-- surfaced an agency is doing the expensive work — a conference booth or a
-- webinar 200 days before an RFP — while the last touch before conversion is
-- usually a cheap nurture email taking credit for someone else's pipeline.
-- Last touch is computed alongside so the two can be compared rather than
-- argued about; neither is "right", but only one can be the default.
--
-- Cost per lead is a campaign's spend divided by the leads that touched it, so a
-- lead touched by three campaigns carries the cost of whichever one is being
-- credited, not the sum of all three (which would triple-count spend).

with members as (

    select * from {{ ref('stg_marketing__campaign_members') }}

),

campaigns as (

    select * from {{ ref('stg_marketing__campaigns') }}

),

leads as (

    select * from {{ ref('stg_marketing__leads') }}

),

opportunities as (

    select * from {{ ref('int_opportunity_enriched') }}

),

touches as (

    select
        lead_id,
        campaign_id,
        joined_at,
        row_number() over (partition by lead_id order by joined_at asc,  member_id) as first_touch_rank,
        row_number() over (partition by lead_id order by joined_at desc, member_id) as last_touch_rank,
        count(*)    over (partition by lead_id)                                     as touch_count
    from members

),

campaign_cost as (

    select
        c.campaign_id,
        c.campaign_name,
        c.channel,
        c.spend,
        count(distinct m.lead_id)                            as leads_touched,
        c.spend / nullif(count(distinct m.lead_id), 0)       as cost_per_lead
    from campaigns c
    left join members m on m.campaign_id = c.campaign_id
    group by c.campaign_id, c.campaign_name, c.channel, c.spend

),

first_touch as (

    select t.lead_id, t.campaign_id, cc.campaign_name, cc.channel, cc.cost_per_lead
    from touches t
    join campaign_cost cc using (campaign_id)
    where t.first_touch_rank = 1

),

last_touch as (

    select t.lead_id, t.campaign_id, cc.campaign_name, cc.channel, cc.cost_per_lead
    from touches t
    join campaign_cost cc using (campaign_id)
    where t.last_touch_rank = 1

)

select
    l.lead_id,
    l.lead_source,
    l.account_id,
    l.created_at                                        as lead_created_at,
    date_trunc('month', l.created_at)::date             as lead_month,
    l.converted_opportunity_id                          as opportunity_id,

    ft.campaign_id                                      as first_touch_campaign_id,
    ft.campaign_name                                    as first_touch_campaign,
    ft.channel                                          as first_touch_channel,
    ft.cost_per_lead                                    as first_touch_cost,

    lt.campaign_id                                      as last_touch_campaign_id,
    lt.campaign_name                                    as last_touch_campaign,
    lt.channel                                          as last_touch_channel,
    lt.cost_per_lead                                    as last_touch_cost,

    coalesce(ft.cost_per_lead, 0)                       as attributed_marketing_cost,

    coalesce(t.touch_count, 0)                          as campaign_touch_count,
    ft.campaign_id is distinct from lt.campaign_id      as is_multi_touch,

    o.is_won,
    o.is_closed,
    o.amount                                            as opportunity_amount,
    o.contract_type,
    o.region,
    o.close_date

from leads l
left join first_touch ft on ft.lead_id = l.lead_id
left join last_touch  lt on lt.lead_id = l.lead_id
left join (select distinct lead_id, touch_count from touches) t on t.lead_id = l.lead_id
left join opportunities o on o.opportunity_id = l.converted_opportunity_id
