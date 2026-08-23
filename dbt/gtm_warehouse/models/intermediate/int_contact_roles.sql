-- The buying committee, one row per opportunity.
--
-- Government deals fail on stakeholder coverage more than on product: the
-- champion is not the economic buyer and neither is the end user. Flagging which
-- seats were actually filled turns that into something measurable — deals with
-- an engaged economic buyer close materially better, and the ones without tend
-- to be the deals sitting in Pilot forever.

with roles as (

    select * from {{ ref('stg_salesforce__opportunity_contact_roles') }}

),

contacts as (

    select * from {{ ref('stg_salesforce__contacts') }}

),

joined as (

    select
        r.opportunity_id,
        r.contact_id,
        r.contact_role,
        r.is_primary,
        c.contact_name,
        c.job_title
    from roles r
    left join contacts c using (contact_id)

)

select
    opportunity_id,
    count(*)                                                        as stakeholder_count,
    count(distinct contact_role)                                    as distinct_roles,
    bool_or(contact_role = 'Champion')                              as has_champion,
    bool_or(contact_role = 'Economic Buyer')                        as has_economic_buyer,
    bool_or(contact_role = 'Technical')                             as has_technical_evaluator,
    bool_or(contact_role = 'End User')                              as has_end_user,
    bool_or(contact_role = 'Champion') and bool_or(contact_role = 'Economic Buyer')
                                                                    as has_full_buying_committee,
    max(case when contact_role = 'Champion' then contact_name end)  as champion_name,
    max(case when contact_role = 'Economic Buyer' then contact_name end) as economic_buyer_name
from joined
group by opportunity_id
