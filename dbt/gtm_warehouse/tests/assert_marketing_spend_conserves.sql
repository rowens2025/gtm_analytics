-- First-touch attribution must conserve campaign spend.
--
-- Summing attributed_marketing_cost across every lead should return total
-- campaign spend, excluding only campaigns that were never anyone's first touch
-- (whose spend first-touch attribution genuinely cannot assign).
--
-- The failure this guards against is silent and flattering: divide a campaign's
-- budget by every lead it *touched* but charge only the leads it *originated*,
-- and most of the spend evaporates. Cost per lead looks low, campaign ROI looks
-- spectacular, and nothing errors.
--
-- Tolerance is 0.5% to absorb rounding on the per-lead division, not to excuse a
-- structural leak — a real leak is tens of percent, not fractions of one.

with attributed as (

    select sum(attributed_marketing_cost) as attributed_total
    from {{ ref('int_marketing_attribution') }}

),

attributable_spend as (

    -- Campaign spend that first touch is capable of assigning.
    select sum(c.spend) as spend_total
    from {{ ref('stg_marketing__campaigns') }} c
    where exists (
        select 1
        from {{ ref('int_marketing_attribution') }} a
        where a.first_touch_campaign_id = c.campaign_id
    )

)

select
    a.attributed_total,
    s.spend_total,
    a.attributed_total - s.spend_total                              as discrepancy,
    abs(a.attributed_total - s.spend_total) / nullif(s.spend_total, 0) as relative_error
from attributed a
cross join attributable_spend s
where abs(a.attributed_total - s.spend_total) > 0.005 * nullif(s.spend_total, 0)
