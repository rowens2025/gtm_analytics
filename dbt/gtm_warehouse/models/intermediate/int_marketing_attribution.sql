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
-- **Cost allocation must conserve spend.** A campaign's budget is divided by the
-- leads it *originated* (where it was the first touch), not by every lead it
-- touched. Dividing by all touches and then charging only the first-touch leads
-- silently drops the majority of every campaign's budget: a campaign that is
-- first touch for a third of the leads it reaches would have two-thirds of its
-- spend disappear, and campaign ROI comes out roughly three times too flattering.
--
-- With this allocation, summing attributed_marketing_cost over all leads returns
-- total campaign spend exactly — apart from campaigns that were never anyone's
-- first touch, whose spend first-touch attribution genuinely cannot assign.
-- Those are surfaced rather than buried (see the unattributed flag below); that
-- is a real property of the attribution model, not a bug to paper over.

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

-- How many leads each campaign originated, and how many it closed out. These are
-- the two denominators — one per attribution model.
touch_counts as (

    select
        campaign_id,
        count(*) filter (where first_touch_rank = 1)         as first_touch_leads,
        count(*) filter (where last_touch_rank = 1)          as last_touch_leads,
        count(*)                                             as leads_touched
    from touches
    group by campaign_id

),

campaign_cost as (

    select
        c.campaign_id,
        c.campaign_name,
        c.channel,
        c.spend,
        coalesce(tc.leads_touched, 0)                        as leads_touched,
        coalesce(tc.first_touch_leads, 0)                    as first_touch_leads,
        coalesce(tc.last_touch_leads, 0)                     as last_touch_leads,
        -- Spend over originated leads: this is what makes the total conserve.
        c.spend / nullif(tc.first_touch_leads, 0)            as first_touch_cost_per_lead,
        c.spend / nullif(tc.last_touch_leads, 0)             as last_touch_cost_per_lead,
        coalesce(tc.first_touch_leads, 0) = 0                as spend_unattributable_first_touch
    from campaigns c
    left join touch_counts tc on tc.campaign_id = c.campaign_id

),

first_touch as (

    select
        t.lead_id,
        t.campaign_id,
        cc.campaign_name,
        cc.channel,
        cc.first_touch_cost_per_lead as cost_per_lead
    from touches t
    join campaign_cost cc using (campaign_id)
    where t.first_touch_rank = 1

),

last_touch as (

    select
        t.lead_id,
        t.campaign_id,
        cc.campaign_name,
        cc.channel,
        cc.last_touch_cost_per_lead as cost_per_lead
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
