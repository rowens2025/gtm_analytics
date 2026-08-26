"""Author the metric-definition seed.

`dim_metrics` is the contract between the warehouse and everyone reading it: one
row per metric, with a definition an executive can read and a definition an
analyst can implement. It is written here rather than hand-edited as CSV because
the text fields are full of commas and the quoting has to be right every time.

Run from the repo root:  python scripts/build_metric_seed.py
"""
from __future__ import annotations

import csv
import os

COLS = [
    "metric_key", "metric_name", "metric_family", "plain_english_definition",
    "technical_definition", "formula", "numerator_description", "denominator_description",
    "format_type", "includes", "excludes", "grain", "source_model", "is_available",
    "reliability_note", "business_context",
]

METRICS: list[dict] = []


def m(key, name, family, plain, tech, formula, num, den, fmt, inc, exc, grain, src,
      avail=True, caveat="", ctx=""):
    """Two different kinds of note, kept apart on purpose.

    caveat (reliability_note). How much to trust the number. Populated where the
        inputs are modelling choices rather than measurements, which is exactly
        the set of metrics people quote most confidently.

    ctx (business_context). When this is the right metric to look at, which
        go-to-market motion it suits, and what it should be read beside. A metric
        can be perfectly reliable and still be the wrong question: NRR is precise
        and near-useless for a business that sells its whole footprint up front.
    """
    METRICS.append(dict(zip(COLS, [key, name, family, plain, tech, formula, num, den, fmt,
                                   inc, exc, grain, src, str(avail).lower(), caveat, ctx])))


# --------------------------------------------------------------------------
# Revenue & retention

m("arr", "Annual Recurring Revenue", "Revenue & retention",
  "The annualised value of everything our customers are currently subscribed to.",
  "Sum of active subscription line-item annual amounts at a month boundary, rolled from product level to account level and then to the total.",
  "sum(monthly_amount x 12) for lines where effective_date <= month_start and (end_date is null or end_date > month_start)",
  "Active line-item annual amounts", "N/A", "currency",
  "All recurring subscription revenue: core platform, add-on modules, seat-based charges.",
  "One-off implementation fees, professional services, anything non-recurring.",
  "account x month", "fct_arr_snapshot",
  ctx="The denominator of almost everything else here, and the only metric on the page that is a direct "
  "measurement rather than a rate or a ratio. Worth stating because it anchors the others: a 4% churn rate on "
  "$89M means something different from 4% on $9M.")

m("mrr", "Monthly Recurring Revenue", "Revenue & retention",
  "The monthly version of ARR - what customers pay us each month.",
  "ARR divided by twelve at the same grain.",
  "arr / 12", "Annual recurring revenue", "12", "currency",
  "The same scope as ARR.", "The same exclusions as ARR.",
  "account x month", "fct_arr_snapshot")

m("new_arr", "New ARR", "Revenue & retention",
  "Revenue from agencies paying us for the very first time.",
  "ARR in the first month an account has any ARR, classified as movement_type = 'New'.",
  "sum(arr) where movement_type = 'New'",
  "First-month ARR of brand new accounts", "N/A", "currency",
  "First-ever ARR for a logo we have never billed before.",
  "Expansion on existing accounts, and reactivations of previously churned accounts - those are their own buckets.",
  "account x month", "fct_arr_movement")

m("expansion_arr", "Expansion ARR", "Revenue & retention",
  "Extra revenue from customers we already had - they bought more.",
  "Positive month-over-month ARR delta for an account that already had ARR in the prior month.",
  "sum(arr - prior_arr) where prior_arr > 0 and arr > prior_arr",
  "Month-over-month ARR increase on existing accounts", "N/A", "currency",
  "Upsell to a higher tier, cross-sell of additional modules, seat growth on existing modules.",
  "New logos - a first-time customer is never expansion, no matter how large the deal.",
  "account x month", "fct_arr_movement")

m("contraction_arr", "Contraction ARR", "Revenue & retention",
  "Revenue lost from customers who cut back but did not leave.",
  "Negative month-over-month ARR delta for an account whose ARR stayed above zero. The mirror image of expansion.",
  "sum(prior_arr - arr) where arr > 0 and arr < prior_arr",
  "Month-over-month ARR decrease on surviving accounts", "N/A", "currency",
  "Seat reductions, dropped add-on modules, downgrades to a cheaper tier.",
  "Accounts that went to zero - that is churn, not contraction.",
  "account x month", "fct_arr_movement")

m("churned_arr", "Churned ARR", "Revenue & retention",
  "Revenue lost from customers who left entirely.",
  "The account's prior-month ARR in the month its ARR falls to zero.",
  "sum(prior_arr) where arr = 0 and prior_arr > 0",
  "Last known ARR of accounts that went to zero", "N/A", "currency",
  "Full loss of an agency: non-renewal, cancellation, subscription end.",
  "Partial reductions, which are contraction.",
  "account x month", "fct_arr_movement")

m("reactivation_arr", "Reactivation ARR", "Revenue & retention",
  "Revenue from agencies that had left and came back.",
  "ARR in a month where an account returns to non-zero after previously churning.",
  "sum(arr) where prior_arr = 0 and arr > 0 and prior_active_months > 0",
  "ARR of returning accounts", "N/A", "currency",
  "Previously churned agencies signing again.",
  "Brand new logos, which are new_arr, and continuously active accounts.",
  "account x month", "fct_arr_movement")

m("net_new_arr", "Net New ARR", "Revenue & retention",
  "The bottom line of the ARR waterfall - everything gained minus everything lost.",
  "New plus expansion plus reactivation, less contraction and churn. Reconciles exactly to the month-over-month change in total ARR.",
  "new_arr + expansion_arr + reactivation_arr - contraction_arr - churned_arr",
  "All ARR gains", "All ARR losses", "currency",
  "Every movement bucket in the period.",
  "Nothing - this is the complete bridge.",
  "month", "fct_arr_movement")

m("nrr", "Net Revenue Retention", "Revenue & retention",
  "How much revenue we kept and grew from the customers we already had. Above 100% means expansion outweighed losses.",
  "Measured on a fixed starting cohort: take the accounts with ARR at period start, then track only those accounts forward.",
  "(start_arr + expansion - contraction - churn) / start_arr",
  "Starting ARR plus expansion, less contraction and churn, for the starting cohort only",
  "ARR of the starting cohort at period start", "percent",
  "Existing-customer upsell, cross-sell and seat growth, offset by their downgrades and churn.",
  "New logos acquired during the period - excluded by design, because NRR measures retention of a fixed cohort.",
  "cohort x period", "fct_retention_bridge", True,
  "Cohort-based and therefore lagging: the most recent complete cohort is twelve months old, so NRR tells "
  "you what the book did, not what it is doing. Pair it with the ARR waterfall for the current quarter.",
  ctx="The single most useful metric in a land-and-expand business, which this is: agencies start on the Core "
  "Platform and grow through add-on modules, more seats, and neighbouring jurisdictions. Expansion is the growth "
  "engine, so NRR measures the engine directly. Read it differently for a motion that sells the full footprint "
  "up front on a multi-year enterprise contract - there NRR is structurally pinned near 100% because there is "
  "nothing left to expand into, and a modest number reflects the contract shape rather than unhappy customers. "
  "In that world GRR and logo retention carry the signal, and expansion appears at renewal as a step change "
  "rather than a trend. The trap is comparing NRR across companies with different motions and reading the "
  "difference as quality. NRR also says nothing about new-logo growth - the SaaS quick ratio is the metric that "
  "combines both.")

m("grr", "Gross Revenue Retention", "Revenue & retention",
  "How much revenue we kept from existing customers before counting any growth. It caps at 100% - it is the retention floor.",
  "The same starting cohort as NRR, with expansion excluded from the numerator.",
  "(start_arr - contraction - churn) / start_arr",
  "Starting ARR less contraction and churn", "ARR of the starting cohort at period start", "percent",
  "Contraction and churn on the starting cohort.",
  "Expansion - that is the only difference from NRR - and new logos.",
  "cohort x period", "fct_retention_bridge", True,
  "The more comparable of the two retention metrics across business models, because it strips out the one "
  "component that depends on whether a company sells incrementally or all at once. Where a motion has little "
  "room to expand - enterprise deals sold up front - GRR is the honest headline and NRR mostly restates it. "
  "GRR cannot exceed 100% by construction; if it ever does, new or reactivated revenue has leaked into the "
  "cohort, which a singular dbt test checks on every run.")

m("saas_quick_ratio", "SaaS Quick Ratio", "Revenue & retention",
  "For every dollar of revenue we lost, how many did we add. Above four is excellent; below one means the "
  "business is shrinking.",
  "Gross ARR added - new logos, expansion and reactivation - divided by gross ARR lost to contraction and "
  "churn, over the same period. Both halves come straight from the ARR movement buckets, so it reconciles to "
  "the waterfall.",
  "(new_arr + expansion_arr + reactivation_arr) / (contraction_arr + churned_arr)",
  "All ARR added in the period", "All ARR lost in the period", "ratio",
  "Every gain and every loss in the window, new logos included.",
  "Nothing - unlike NRR, this deliberately counts new business.",
  "period", "fct_arr_movement", True,
  "Sensitive to period length and to a single large loss. One $2M churn in a quiet quarter can halve it, so "
  "read the trend rather than a point, and check the waterfall underneath before reacting.",
  ctx="This is the metric that answers the question NRR cannot: NRR measures how the existing book behaved and "
  "deliberately excludes new logos, so a company can post 120% NRR while acquiring nothing. The quick ratio "
  "puts acquisition, expansion and losses in one number - growth and retention together - which is why RevOps "
  "reaches for it when asked 'is the top line healthy' rather than 'is the base healthy'. Use the pair: NRR for "
  "whether the installed base is compounding, quick ratio for whether total growth outpaces total leakage, and "
  "the ARR waterfall when either moves and you need to know which bucket did it.")

m("logo_churn", "Logo Churn Rate", "Revenue & retention",
  "The share of customers who left, counting agencies rather than dollars.",
  "Distinct accounts with a churn event in the period, over accounts active at period start.",
  "churned_accounts / accounts_at_period_start",
  "Accounts whose ARR went to zero in the period", "Accounts with ARR at period start", "percent",
  "Any agency that stopped paying entirely.",
  "Downgrades, and accounts that churned and reactivated within the same period.",
  "period", "fct_arr_movement")

m("logo_retention", "Logo Retention Rate", "Revenue & retention",
  "The share of customers who stayed.",
  "One minus logo churn, on the same cohort.",
  "1 - logo_churn", "Accounts retained", "Accounts at period start", "percent",
  "Agencies still paying at period end.", "New logos won during the period.",
  "period", "fct_arr_movement")

m("customer_count", "Customer Count", "Revenue & retention",
  "How many agencies are paying us right now.",
  "Distinct accounts with ARR above zero at the month boundary.",
  "count(distinct account_id) where arr > 0",
  "Accounts with active ARR", "N/A", "integer",
  "Any agency with live recurring revenue.", "Prospects, and churned agencies.",
  "month", "fct_arr_snapshot")

m("renewal_rate", "Renewal Rate", "Revenue & retention",
  "The share of renewal decisions that went our way.",
  "Won renewal opportunities over all closed renewal opportunities in the period.",
  "won_renewals / (won_renewals + lost_renewals)",
  "Renewal opportunities closed won", "All closed renewal opportunities", "percent",
  "Contract renewals that reached a decision.",
  "Renewals still open, and new-business or expansion deals.",
  "period", "fct_opportunities")

# --------------------------------------------------------------------------
# Retention decomposition

m("expansion_contribution_pct", "Expansion Contribution", "Revenue & retention",
  "How many points of our NRR come from existing customers growing.",
  "Expansion ARR for the cohort as a percentage of the cohort's starting ARR - an additive component of NRR.",
  "expansion_arr / start_arr",
  "Expansion ARR on the starting cohort", "Starting ARR of the cohort", "percent",
  "Upsell, cross-sell and seat growth within the cohort.",
  "New logos, which never enter the cohort.",
  "cohort x period x dimension", "fct_retention_bridge")

m("contraction_drag_pct", "Contraction Drag", "Revenue & retention",
  "How many points of NRR we lose to customers cutting back.",
  "Contraction ARR for the cohort as a percentage of starting ARR - subtracts from NRR.",
  "contraction_arr / start_arr",
  "Contraction ARR on the starting cohort", "Starting ARR of the cohort", "percent",
  "Downgrades and seat reductions within the cohort.",
  "Full churn, which is counted separately.",
  "cohort x period x dimension", "fct_retention_bridge")

m("churn_drag_pct", "Churn Drag", "Revenue & retention",
  "How many points of NRR we lose to customers leaving.",
  "Churned ARR for the cohort as a percentage of starting ARR - subtracts from NRR.",
  "churned_arr / start_arr",
  "Churned ARR on the starting cohort", "Starting ARR of the cohort", "percent",
  "Complete loss of a cohort account.",
  "Partial reductions, which are contraction.",
  "cohort x period x dimension", "fct_retention_bridge")

m("retention_driver", "Retention Driver", "Revenue & retention",
  "A one-word verdict on why retention looks the way it does: expansion-led, churn-light, both, or at risk.",
  "Rule over the decomposed components: expansion-led when expansion exceeds ten points and outweighs the drags; churn-light when combined drag is under five points; both when both hold; at risk when NRR is below 100%.",
  "case on expansion_pct, contraction_pct, churn_pct", "N/A", "N/A", "ratio",
  "The decomposed NRR components for the cohort and slice.",
  "Slices with too little starting ARR to be meaningful.",
  "cohort x period x dimension", "fct_retention_bridge")

# --------------------------------------------------------------------------
# Market & white space
#
# The inside half of market sizing. Sizing the outside market needs a purchased
# jurisdiction file matched to CRM accounts; sizing the installed base needs
# nothing the company does not already have, so it is the half built first.
#
# Everything here is valued at what comparable agencies actually pay, not at list
# price, because nothing in this motion is sold at list. The list-priced version
# is carried beside it in exactly the way same-period CAC is carried beside the
# lagged one: available for comparison, deliberately not the default.

m("whitespace_arr", "White Space ARR", "Market & white space",
  "What our current customers would pay us if they bought every module they do not already have.",
  "Sum of whitespace_value across active customers and the catalogue modules they do not own, each valued at the median realised annual amount for that module among owners of the same contract type.",
  "sum(whitespace_value) where not is_owned",
  "Unowned modules, priced at realised peer rates", "N/A", "currency",
  "Modules absent from an agency that is paying us today, priced at what agencies like them actually pay.",
  "Churned and never-won agencies - selling those is a win-back or a new logo, not expansion. Seat growth on modules already owned, which is real expansion revenue but is not white space. Any module the account already holds. Agencies that signed part-way through the current month and are not yet billing at the month boundary - they are sold but not yet installed, and counting them adds a full catalogue of opportunity they have just bought.",
  "account x module", "fct_module_whitespace",
  caveat="A modelled ceiling, not a pipeline. It assumes every agency buys everything, which none of them will, "
  "and it prices each module at the median of what peers pay rather than at any quoted figure. Treat the total as "
  "the size of the board rather than a forecast - the share of it that converts is what the expansion rate in "
  "fct_arr_movement actually measures. Rows resting on fewer than five paying peers fall back to a wider basis and "
  "say so in pricing_basis.",
  ctx="The right first question for a land-and-expand business, and the one most often skipped in favour of new "
  "logos. An expansion into a live agency is sole-source in this motion, so it skips the procurement cycle that "
  "makes new business take 108 to 182 days. Read it beside expansion ARR: a large white space with flat expansion "
  "is a coverage problem, not a product problem.")

m("whitespace_arr_at_list", "White Space ARR at List Price", "Market & white space",
  "The same unsold modules, valued at published list price instead of at what agencies really pay.",
  "Sum of list_price_annual across active customers and the catalogue modules they do not own.",
  "sum(list_price_monthly x 12) where not is_owned",
  "Unowned modules at list price", "N/A", "currency",
  "The same population as White Space ARR. Only the price basis differs.",
  "The same exclusions as White Space ARR.",
  "account x module", "fct_module_whitespace",
  caveat="Deliberately the naive number. A won deal splits its ACV across the modules it included, and a module "
  "added later is priced off the account existing ARR, so realised price tracks agency size far more closely than "
  "it tracks the price book. This understates the segments paying above list and overstates the ones below it.",
  ctx="Present so the two bases can be compared rather than argued about. The gap between this and White Space ARR "
  "is itself the finding: where it is large, sizing the opportunity at list price is hiding most of it.")

m("expansion_headroom", "Expansion Headroom", "Market & white space",
  "How much bigger the customers we already have could get without winning a single new agency.",
  "White space ARR divided by current ARR across active customers.",
  "whitespace_arr / current_arr",
  "White space ARR", "Current ARR of active customers", "ratio",
  "Active paying agencies and the modules they have not bought.",
  "New logos of any kind, and churned agencies.",
  "portfolio, sliceable by contract type", "fct_module_whitespace",
  caveat="Inherits every assumption in White Space ARR, including that the full catalogue fits every agency. Some "
  "modules will never suit some jurisdictions and nothing here models that, so read it as an upper bound that is "
  "loosest for the smallest agencies.",
  ctx="The ratio travels where the absolute number does not. A $40k opportunity inside a $90k municipal agency is a "
  "different conversation from the same $40k inside a $600k military one, and only the ratio tells them apart. "
  "Above roughly 1.0 the installed base is worth more unsold than sold, which is a strong argument for funding "
  "customer success ahead of new-business headcount.")

m("module_attach_rate", "Module Attach Rate", "Market & white space",
  "The share of our paying customers who have bought a given module.",
  "Active customers holding a live line item for the module, divided by all active customers.",
  "accounts_attached / eligible_accounts",
  "Active customers owning the module", "All active customers", "percent",
  "Every currently paying agency, whether or not they were ever offered the module.",
  "Churned agencies, open prospects, and agencies sold but not yet billing at the current month boundary. Trial or unbilled access, which does not exist in this billing model.",
  "module", "fct_whitespace_by_module",
  ctx="Where an expansion motion should point. A module at 20% attach with a large remainder is a campaign worth "
  "running; one at 85% is nearly finished and the same effort is better spent elsewhere. Read beside feature "
  "adoption, which measures whether they use what they bought - high attach with low adoption is a renewal risk "
  "dressed up as a win.")

m("modules_per_customer", "Modules per Customer", "Market & white space",
  "How many of our five modules the average paying agency has bought.",
  "Mean count of distinct owned modules across active customers.",
  "count(distinct product_code) / count(distinct account_id), owned lines only",
  "Owned module count", "Active customers", "ratio",
  "Core platform and add-on modules alike, counted once each per agency.",
  "Modules held by churned agencies, and seats within a module - this counts breadth, not depth.",
  "portfolio, sliceable by contract type", "fct_module_whitespace",
  ctx="The simplest read on whether land-and-expand is working, and it moves slowly enough to be a real target. "
  "Breadth and depth grow differently here: military agencies expand mostly by adding modules, municipal ones "
  "mostly by adding seats, so this rises fastest in the segments that expand by cross-sell.")

m("addressable_arr", "Addressable ARR", "Market & white space",
  "What our current customers would pay us in total if they bought the whole catalogue - what they already pay, plus what they have not bought.",
  "Captured ARR plus white space ARR at the same month boundary.",
  "captured_arr + whitespace_arr",
  "Current ARR plus unsold modules at peer prices", "N/A", "currency",
  "Every paying agency and every module in the catalogue, sold or not.",
  "The 2,400-jurisdiction universe outside the customer list. This is the ceiling on the installed base, not on the market.",
  "month x contract type", "fct_market_capture",
  caveat="Named addressable rather than total on purpose. It is a real denominator - every agency in it is one we "
  "already bill - which is exactly what a market-sized TAM is not. Sizing the outside market needs a purchased "
  "jurisdiction file matched to CRM accounts, and until that exists this is the only capture rate here that divides "
  "by something measured.",
  ctx="Read as the ceiling on land-and-expand. It grows when we win logos and when peers pay more, so a rising "
  "number is not automatically good news - check whether captured ARR rose with it or the gap simply widened.")

m("capture_rate", "Capture Rate", "Market & white space",
  "How much of what our existing customers could pay us we have actually sold them.",
  "Captured ARR divided by addressable ARR at a month boundary.",
  "captured_arr / (captured_arr + whitespace_arr)",
  "Current ARR of paying agencies", "Current ARR plus unsold modules at peer prices", "percent",
  "Paying agencies and the full module catalogue, priced at what comparable agencies actually pay.",
  "New logos not yet billing, churned agencies, and everything outside the customer list.",
  "month x contract type", "fct_market_capture",
  ctx="A level, not a rate of change - it moves slowly and it is the number to anchor on. It has held between 70% "
  "and 78% in every month the customer base was more than a handful of agencies, and the 55% in the opening month "
  "is a single customer rather than a starting point. The flatness is the finding: for three years cross-sell has "
  "kept pace with new logos without ever pulling ahead of them. Read it beside capture velocity, because a high "
  "level with a near-zero velocity means the easy cross-sell is finished, not that the motion is healthy.")

m("capture_velocity", "Capture Velocity", "Market & white space",
  "How much of the white space still on the table we converted this month.",
  "ARR newly attached to agencies that were already paying last month, divided by the white space available at the start of the month.",
  "captured_this_month / opening_whitespace_arr",
  "ARR from modules newly attached to existing customers", "White space at the start of the month", "percent",
  "Modules appearing inside an agency that was already a paying customer in the prior month.",
  "Modules that arrive with a brand new logo - that is land, not cross-sell, and counting it would let a strong "
  "new-business quarter disguise an expansion motion that had stopped. Seat growth on modules already owned.",
  "month x contract type", "fct_market_capture",
  caveat="Lumpy at the monthly grain. A single military module add can be three times a quiet month, and a segment "
  "of sixty agencies genuinely produces a handful of cross-sell events a month, so is_reliable is judged on the "
  "trailing quarter rather than on the month in isolation. Read the trend, not the tick.",
  ctx="The number that reacts to whether anyone is actually working the base, which capture rate is far too slow to "
  "show. Military runs about 3.5% a month against Municipal at 0.6% - the same gap the declared expansion rates "
  "predict, measured back out of the billing data rather than assumed.")

m("months_to_saturation", "Months to Saturation", "Market & white space",
  "At the pace of the last three months, how long until there is nothing left to cross-sell the customers we have.",
  "White space ARR divided by the trailing three-month average of newly captured ARR.",
  "whitespace_arr / captured_trailing_3m",
  "White space ARR remaining", "Trailing three-month average monthly capture", "integer",
  "The installed base only, at the current pace of cross-sell.",
  "Any new logo won between now and then, which is the largest thing this ignores - the denominator is fixed while "
  "the numerator is not.",
  "month x contract type", "fct_market_capture",
  caveat="A pace projection, not a plan. It assumes the last quarter repeats and that the base stops growing, and "
  "neither will be true. Null rather than a very large number when nothing has moved, because a blank meter is "
  "honest and a five-figure month count reads as a forecast. Read is_reliable before quoting a segment: cross-sell "
  "in a base this size is a handful of events a quarter, and most segments including Military currently fail that "
  "threshold, which makes their runway a direction rather than a date.",
  ctx="The runway question. Military is near saturation at roughly nine months, so its expansion revenue has a "
  "visible end and the growth has to come from new logos; Municipal has years of runway and a velocity near zero, "
  "which is a coverage problem rather than a market one. Those two need opposite investments, and only this metric "
  "separates them.")

# --------------------------------------------------------------------------
# Market & penetration
#
# The outside half. The jurisdiction file is the universe here, and it carries no
# size attribute at all, so every jurisdiction counts once and nothing below is
# population weighted. Where a value is attached to an unwon jurisdiction it is
# what a won agency in the same region actually landed at, on the same principle
# as the white-space models: realised amounts, never list price.

m("market_penetration", "Market Penetration", "Market & penetration",
  "The share of all the jurisdictions in our market that are paying us today.",
  "Live customers at the latest month boundary divided by the count of jurisdictions in the universe.",
  "live_customers / jurisdictions",
  "Jurisdictions billing at the month boundary", "All jurisdictions in the universe", "percent",
  "Every jurisdiction in the market file, whether or not sales has ever worked it.",
  "Nothing. This is the one rate here whose denominator is the whole market rather than a worked subset.",
  "region", "fct_market_penetration",
  caveat="Every jurisdiction counts as one slot. The market file has an id, a name, a region and a state code "
  "and no measure of size, so a state capital and a small rural district weigh the same. A population or budget "
  "file would fix this and there is not one here.",
  ctx="The number that reframes everything else on this page. Capture rate says we hold about three quarters of "
  "what our existing customers could pay us; penetration says those customers are under a fifth of the "
  "jurisdictions that exist. Read together they say the installed base is nearly worked out and the market is "
  "barely started, which points investment at new logos rather than at cross-sell.")

m("market_coverage", "Market Coverage", "Market & penetration",
  "The share of jurisdictions sales has ever worked, won or not.",
  "Jurisdictions with any CRM account attached, divided by the universe.",
  "worked_jurisdictions / jurisdictions",
  "Jurisdictions with a CRM account", "All jurisdictions in the universe", "percent",
  "Any jurisdiction that has ever had an account record, including prospects that never bought and customers that churned.",
  "Jurisdictions that have never appeared in the CRM at all.",
  "region", "fct_market_penetration",
  ctx="Separates a coverage problem from an execution one, which penetration alone cannot. A third of the market "
  "has ever been touched and around three fifths of that third eventually bought, so the ceiling on growth is "
  "currently how many jurisdictions get worked rather than how well they convert. Read beside conversion of "
  "worked: if coverage is low and conversion is high, the answer is capacity, not enablement.")

m("untouched_jurisdictions", "Untouched Jurisdictions", "Market & penetration",
  "How many jurisdictions have never been contacted at all.",
  "Count of jurisdictions with no CRM account, no lead and no opportunity, ever.",
  "count(*) where market_status is Untouched",
  "Jurisdictions with no CRM presence", "N/A", "integer",
  "Jurisdictions absent from the CRM entirely.",
  "Jurisdictions worked and lost, and jurisdictions that churned. Both have been contacted and neither is cold ground.",
  "region", "fct_market_penetration",
  ctx="Two thirds of the market, and the cleanest statement of how early this business is. Roughly half of them "
  "sit next to a jurisdiction that is already a live customer, which is where the measured foothold effect makes "
  "them worth calling first rather than in map order.")

m("total_market_value", "Total Market Value", "Market & penetration",
  "What the whole market would be worth to us if every jurisdiction bought at the rate agencies here actually land.",
  "Current ARR plus every jurisdiction we do not bill, valued at the median landed ARR of won agencies in the same region.",
  "captured_arr + (jurisdictions - live_customers) x median_landed_arr",
  "Current ARR plus unwon jurisdictions at regional landed rates", "N/A", "currency",
  "Every jurisdiction in the universe: billing, worked, churned and untouched.",
  "Expansion beyond the landing deal. This values a jurisdiction at what a new agency signs for, not at what it grows into, which is what white space measures separately.",
  "region", "fct_market_penetration",
  caveat="An upper bound resting on two assumptions the data cannot check. The 800 jurisdictions sales has worked "
  "were the ones it judged most winnable, so the untouched 1,600 are unlikely to land at the same rate, and no "
  "jurisdiction here carries a size. Read it as the order of magnitude of the board rather than as a number to "
  "plan against.",
  ctx="Sets the scale of the opportunity outside the customer list, which addressable ARR deliberately excludes. "
  "The gap between the two is the point: the installed base could roughly double if it bought everything, while "
  "the market beyond it is several times larger than the company at its current landing rates.")

m("value_capture_rate", "Value Capture Rate", "Market & penetration",
  "The share of the whole market value we have actually captured.",
  "Current ARR divided by total market value at the same month boundary.",
  "captured_arr / total_market_value",
  "Current ARR", "Current ARR plus unwon jurisdictions at regional landed rates", "percent",
  "The same population as Total Market Value.",
  "The same exclusions as Total Market Value.",
  "region", "fct_market_penetration",
  caveat="Inherits every assumption in Total Market Value, and moves whenever the landed-ARR median moves, which "
  "is a measurement of recent deals rather than a property of the market.",
  ctx="The outside-market twin of capture rate, and the contrast is the finding. Capture of the installed base "
  "sits in the mid seventies; capture of the market sits near a fifth. A business can be nearly finished on the "
  "first and barely started on the second, and confusing the two is how a land-and-expand company talks itself "
  "into funding cross-sell while the market is still open.")

m("footholded_targets", "Footholded Targets", "Market & penetration",
  "How many jurisdictions we do not bill sit next door to one we do.",
  "Count of jurisdictions with no live subscription that have at least one adjacent jurisdiction billing at the latest month boundary.",
  "count of unwon jurisdictions where live_neighbour_customers > 0",
  "Unwon jurisdictions with a live neighbour", "N/A", "integer",
  "Untouched, engaged and lapsed jurisdictions alike, provided a neighbour is live now.",
  "Neighbours that were customers once and are not now. A lapsed neighbour is not a reference.",
  "region", "fct_market_penetration",
  caveat="Warmth is measured on today's neighbours, while the uplift it implies was measured on deals whose "
  "neighbours were live at the time. The two agree in aggregate and can differ for any single jurisdiction.",
  ctx="The warm half of the remainder, and the list to work before the cold one. The foothold effect is measured "
  "rather than assumed and it is not uniform: it roughly doubles the municipal win rate and does nothing at all "
  "for state agencies, so it should change the order of a call list rather than the size of a target.")

# --------------------------------------------------------------------------
# Pipeline & sales

m("win_rate", "Win Rate", "Pipeline",
  "Of the deals that reached a decision, the share we won.",
  "Won over won plus lost, restricted to the conversion-measurable population: new business, lead-attributable, and old enough to have resolved.",
  "won_opportunities / (won_opportunities + lost_opportunities)",
  "Opportunities closed won", "Opportunities closed won plus closed lost", "percent",
  "New-business deals with a traceable lead that have had time to resolve.",
  "Open deals, expansion and renewal deals, the pre-window installed base (won by definition, with no funnel), and deals too recent to have resolved.",
  "segment x period", "fct_opportunities",
  ctx="Most useful cut by contract type rather than blended, because these segments are genuinely different "
  "businesses: municipal deals are smaller, faster and harder to win; military are larger, slower and win more "
  "often. A blended win rate moves whenever the mix moves, which looks like performance change and is not. "
  "Pair with sales cycle and average ACV - a lower win rate on a much larger deal can be the better business.")

m("segment_win_rate", "Win Rate by Segment", "Pipeline",
  "Win rate split by contract type, so the municipal, military and land-management motions can be compared.",
  "Win rate computed per contract_type, optionally split by foothold, with sample size exposed alongside.",
  "won / (won + lost) grouped by contract_type",
  "Won deals in the segment", "Closed deals in the segment", "percent",
  "The same population as win_rate, grouped.", "The same exclusions as win_rate.",
  "contract_type x foothold", "fct_segment_funnel")

m("pipeline_created", "Pipeline Created", "Pipeline",
  "The value of new opportunities that entered the pipeline in the period.",
  "Sum of amount for opportunities whose created date falls in the period, regardless of later outcome.",
  "sum(amount) where created_month = period",
  "Amount of opportunities created", "N/A", "currency",
  "Every opportunity created in the period, open or since closed.",
  "Opportunities created earlier that are still open - those are open pipeline, not newly created.",
  "period", "fct_opportunities")

m("open_pipeline", "Open Pipeline", "Pipeline",
  "The total value of deals currently in play.",
  "Sum of amount for opportunities that are not closed as at the snapshot date.",
  "sum(amount) where is_closed = false",
  "Amount of open opportunities", "N/A", "currency",
  "All open deals at any stage, unweighted.",
  "Closed deals of any kind, and probability weighting - see weighted_pipeline_value.",
  "snapshot date", "fct_pipeline_snapshot")

m("pipeline_coverage", "Pipeline Coverage", "Pipeline",
  "How many times over our open pipeline covers the quota we need to hit. Around 3x is the usual comfort level.",
  "Open pipeline in the period divided by the quota for the same period and scope.",
  "open_pipeline / quota", "Open pipeline value", "Quota for the period", "ratio",
  "Open opportunities expected to close in the period, and the assigned quota.",
  "Closed-won bookings already banked.",
  "rep or team x fiscal period", "fct_pipeline_snapshot",
  ctx="A leading indicator, and the earliest one available - it moves a full sales cycle before bookings do. The "
  "3x rule of thumb is only meaningful against this segment's own win rate: at a 15% win rate, 3x coverage is "
  "not enough, and at 35% it is more than needed. Check coverage against the segment mix in the pipeline, not "
  "against the benchmark.")

m("weighted_pipeline_value", "Weighted Pipeline Value", "Pipeline",
  "Open pipeline discounted by how likely each deal actually is to close, based on its stage and segment.",
  "Each open opportunity's amount multiplied by the historical probability of eventually winning from its current stage, for its contract type and foothold state.",
  "sum(amount x p_win_from_stage[stage, contract_type, foothold])",
  "Probability-weighted amount of open opportunities", "N/A", "currency",
  "All open opportunities with a resolvable stage probability.",
  "Closed deals, and any rep-entered forecast percentage - the weighting is historical, not judgemental.",
  "open opportunity", "fct_pipeline_weighted")

m("p_win_from_stage", "Probability of Winning from Stage", "Pipeline",
  "Given a deal is sitting at this stage today, how often do deals like it eventually get won.",
  "Historical share of opportunities that reached a given stage and went on to close won, cut by contract type and foothold.",
  "won_from_stage / reached_stage",
  "Deals that reached the stage and were later won", "All deals that reached the stage", "percent",
  "Matured, lead-attributable new-business deals that reached the stage.",
  "Deals still open at that stage, which have no known outcome yet.",
  "stage x contract_type x foothold", "fct_stage_conversion")

m("stage_conversion_rate", "Stage Conversion Rate", "Pipeline",
  "The share of deals that move from one stage to the next.",
  "Transitions into the next stage over deals that ever occupied the source stage.",
  "advanced_to_next_stage / reached_stage",
  "Deals advancing to the next stage", "Deals that reached the source stage", "percent",
  "Every observed stage transition in the matured population.",
  "Deals currently sitting in the source stage with no transition yet.",
  "stage_from x stage_to x segment", "fct_stage_conversion")

m("stage_conversion", "Stage Conversion", "Pipeline",
  "How the funnel narrows stage by stage through the sales process.",
  "The full stage-to-stage conversion ladder from Prospecting through to Closed Won.",
  "product of stage_conversion_rate across the ladder",
  "Deals reaching each stage", "Deals reaching the prior stage", "percent",
  "The full opportunity stage ladder.",
  "Pre-opportunity funnel steps - lead, MQL and SQL.",
  "stage", "fct_stage_conversion")

m("sales_cycle_days", "Sales Cycle Length", "Pipeline",
  "How long it takes to land a customer, from opportunity created to won.",
  "Mean days between opportunity created date and close date, on won new-business deals.",
  "avg(close_date - created_date) where is_won and is_new_business",
  "Total days from creation to win", "Number of won new-business deals", "days",
  "Won new-business deals.",
  "Losses, which exit the funnel early - a deal killed in Prospecting after three weeks is not a three-week "
  "sales cycle, and including them roughly halves the figure. Also renewals and expansions, which close in "
  "weeks, and open deals, which have no close date. This matches the cycle length the forecast engine uses.",
  "segment x period", "fct_opportunities")

m("avg_cycle_days", "Average Cycle Days by Segment", "Pipeline",
  "Typical time to close for each contract type - military procurement runs far longer than municipal.",
  "Mean sales cycle days grouped by contract type and foothold.",
  "avg(sales_cycle_days) grouped by contract_type",
  "Days to close", "Closed deals in the segment", "days",
  "Closed, matured deals.", "Open deals.",
  "contract_type x foothold", "fct_segment_funnel")

m("avg_acv", "Average Contract Value", "Pipeline",
  "The typical annual value of a deal we win.",
  "Mean amount across won opportunities.",
  "sum(amount) / count(*) where is_won",
  "Total won amount", "Number of won deals", "currency",
  "Won new-business deals.",
  "Lost and open deals, and multi-year total contract value - this metric is annual.",
  "segment x period", "fct_opportunities")

m("time_in_stage", "Time in Stage", "Pipeline",
  "How long deals sit in each stage before moving on - this is where stalls show up.",
  "Days between entering a stage and leaving it. Open deals are measured to today and flagged as the current stage.",
  "avg(days_in_stage) by stage",
  "Days spent in the stage", "Deals that occupied the stage", "days",
  "Every stage residency, including deals still sitting there.",
  "Terminal stages - Closed Won and Closed Lost have no dwell time.",
  "opportunity x stage", "fct_opportunity_stage_history")

m("quota_attainment", "Quota Attainment", "Efficiency",
  "How much of their target each rep actually delivered.",
  "Closed-won bookings in the fiscal period over the rep's quota for that period.",
  "bookings / quota", "Closed-won bookings", "Assigned quota", "percent",
  "All closed-won bookings credited to the rep in the period.",
  "Open pipeline, and deals credited to another rep.",
  "rep x fiscal period", "fct_opportunities")

# --------------------------------------------------------------------------
# Marketing

m("lead_to_mql", "Lead to MQL Conversion", "Marketing",
  "The share of raw leads that marketing qualifies.",
  "Leads with an MQL timestamp over all leads created in the cohort.",
  "mql_leads / total_leads", "Leads reaching MQL", "All leads created", "percent",
  "Every inbound lead in the cohort.",
  "Leads created too recently to have been worked.",
  "cohort month x segment", "fct_funnel")

m("mql_to_sql", "MQL to SQL Conversion", "Marketing",
  "The share of marketing-qualified leads that sales accepts.",
  "Leads with an SQL timestamp over leads with an MQL timestamp.",
  "sql_leads / mql_leads", "Leads reaching SQL", "Leads reaching MQL", "percent",
  "MQLs in the cohort.", "Leads that never reached MQL.",
  "cohort month x segment", "fct_funnel")

m("sql_to_opportunity", "SQL to Opportunity Conversion", "Marketing",
  "The share of sales-accepted leads that become real opportunities.",
  "Leads with a converted opportunity over leads reaching SQL.",
  "converted_leads / sql_leads", "Leads converting to an opportunity", "Leads reaching SQL", "percent",
  "SQLs in the cohort.", "Leads that never reached SQL.",
  "cohort month x segment", "fct_funnel")

m("sql_to_won", "SQL to Won Conversion", "Marketing",
  "The share of sales-accepted leads that end up as customers.",
  "Leads whose opportunity closed won over leads reaching SQL.",
  "won_leads / sql_leads", "Leads whose deal was won", "Leads reaching SQL", "percent",
  "SQLs old enough for their deal to have resolved.",
  "Leads whose opportunity is still open.",
  "cohort month x segment", "fct_funnel")

m("lead_to_won", "Lead to Won Conversion", "Marketing",
  "End to end: of every lead that comes in, how many become customers.",
  "Leads whose opportunity closed won over all leads in the cohort - the product of every step in the funnel.",
  "won_leads / total_leads", "Leads whose deal was won", "All leads created", "percent",
  "The whole matured cohort.", "Cohorts too recent to have resolved.",
  "cohort month x segment", "fct_segment_funnel")

m("cost_per_lead", "Cost per Lead", "Marketing",
  "What it costs us in campaign spend to generate one lead.",
  "Campaign spend divided by the leads that touched that campaign.",
  "campaign_spend / leads_touched", "Campaign spend", "Distinct leads touched by the campaign", "currency",
  "Paid campaign spend attributable to a campaign.",
  "Sales headcount cost, and organic or referral leads with no campaign touch.",
  "campaign or channel x month", "fct_marketing_performance")

m("campaign_roi", "Campaign ROI", "Marketing",
  "For every dollar spent on a campaign, how much won ARR it produced.",
  "Won ARR attributed to the campaign on a first-touch basis, divided by the campaign's spend.",
  "attributed_won_arr / campaign_spend", "Won ARR attributed to the campaign", "Campaign spend", "ratio",
  "First-touch attributed wins.",
  "Deals with no campaign touch, and pipeline that has not yet closed.",
  "campaign x period", "fct_marketing_performance")

m("pct_leads_with_foothold", "Share of Leads with a Foothold", "Marketing",
  "What share of our incoming leads sit next door to an agency that is already a customer.",
  "Leads whose jurisdiction had at least one adjacent live customer on the day the lead was created.",
  "footholded_leads / total_leads", "Leads with a live neighbouring customer", "All leads", "percent",
  "Adjacency measured as of the lead date, so it reflects what was true at the time.",
  "Neighbours that became customers later - counting those would be hindsight.",
  "segment x period", "fct_foothold",
  ctx="Specific to a land-and-expand motion with geographic adjacency, which is what makes it worth measuring "
  "here rather than assuming. If the uplift is real it is a targeting instruction - work the jurisdictions "
  "next to live customers first - and a forecast lever, because foothold share is something marketing can "
  "actually move. If it were absent this would read 1.0x and the lever would correctly do nothing.")

m("foothold_uplift", "Foothold Uplift", "Marketing",
  "How much more likely we are to win when we already have a customer next door.",
  "Win rate for footholded deals divided by win rate for non-footholded deals, per contract type. Measured from the data, never assumed.",
  "p(win | foothold) / p(win | no foothold)", "Win rate with a foothold", "Win rate without a foothold", "ratio",
  "Matured, lead-attributable new-business deals with a resolvable jurisdiction.",
  "The pre-window installed base, which predates any foothold and would bias the denominator upward.",
  "contract_type", "fct_segment_funnel")

# --------------------------------------------------------------------------
# Efficiency

m("cac", "Customer Acquisition Cost", "Efficiency",
  "What it costs us, all in, to win one new customer.",
  "Sales and marketing spend from the PREVIOUS quarter divided by the new logos won in the current one. "
  "The lag is deliberate: with a sales cycle of 108 days (Municipal) to 182 days (Military), spend does not "
  "produce customers in the quarter it is spent, and dividing same-period spend by same-period wins reads too "
  "cheap while spend is growing and too expensive the moment it is cut. Also computed per customer in "
  "fct_customer_acquisition for finding outliers - the two answer different questions and will not tie.",
  "sm_expense(previous quarter) / new_customers(current quarter)",
  "Total sales and marketing expense in the prior quarter", "New customers acquired this quarter", "currency",
  "Fully loaded sales and marketing spend: headcount, programmes, campaigns, on a one-quarter lag.",
  "Expansion into existing accounts - that spend buys growth, not acquisition.",
  "quarter, and separately per contract type", "fct_sales_expense", True,
  "The number is only as good as its allocation rule. Marketing cost is attributed first-touch; sales cost is "
  "split evenly across a rep's wins that month. Both are defensible and neither is exact. Per-customer CAC "
  "therefore sums to less than period CAC, because the cost of deals that were lost is not pushed onto the "
  "winners - use period CAC (spend / new logos) for board reporting and the per-customer figure for finding "
  "outliers. Segment it before drawing a conclusion: average ACV runs from about $115k (Municipal) to $377k "
  "(Military), so a blended CAC averages together businesses with three-fold different economics and will "
  "flatter or damn whichever mix happens to dominate the quarter. A high CAC in a high-ACV segment is not the "
  "same problem as a high CAC in a low-ACV one. The one-quarter lag is a convention chosen to match the median "
  "cycle; military deals really need two, so their CAC reads slightly cheap here. Sanity check on the "
  "allocation: per-segment CAC currently lands between $94k and $104k across five segments whose ACVs differ "
  "three-fold. That flatness is not a finding about the business - it is the even-split allocation asserting "
  "itself, and it is the clearest available evidence that this number is shaped more by its method than by "
  "reality. Segment-level CAC would need activity data (rep time per deal) to say anything sharper.")

m("cac_by_customer", "CAC by Customer", "Efficiency",
  "What each individual customer cost us to win - so the expensive ones can be named.",
  "Attributed marketing cost for the winning lead plus the rep-period allocation of sales cost, per acquired account.",
  "attributed_marketing_cost + allocated_sales_cost",
  "Marketing cost of the first-touch campaign plus allocated sales expense", "N/A", "currency",
  "First-touch campaign cost and a share of the acquiring rep's period sales expense.",
  "Costs of deals that were never won, which are absorbed into period CAC instead.",
  "account", "fct_customer_acquisition", True,
  "Useful for ranking, misleading as an absolute. A customer looks expensive partly because of when it closed "
  "and how many other deals that rep happened to win that month.")

m("cac_payback_months", "CAC Payback Period", "Efficiency",
  "How many months of a customer's revenue it takes to earn back what we spent winning them.",
  "CAC divided by the monthly gross profit the new ARR generates.",
  "cac / (new_arr x gross_margin / 12)",
  "Customer acquisition cost", "Monthly gross profit from the new ARR", "integer",
  "The same cost scope as CAC, and gross margin on the acquired ARR.",
  "Expansion revenue that arrives later - payback is measured on the landed ARR.",
  "account or period", "fct_customer_acquisition", True,
  "Inherits CAC's allocation caveat, and assumes a 78% gross margin that is stated rather than derived from a "
  "P&L. Ignoring expansion makes it conservative, which is the safer direction to be wrong in.")

m("ltv", "Lifetime Value", "Efficiency",
  "The total gross profit we expect from a customer over their whole life with us.",
  "Average ARR times gross margin divided by the churn rate, giving expected lifetime gross profit.",
  "(avg_arr x gross_margin) / logo_churn_rate",
  "Expected lifetime gross profit", "N/A", "currency",
  "Recurring gross profit over the expected lifetime.",
  "One-off services revenue, and any terminal value beyond the modelled horizon.",
  "segment", "fct_customer_acquisition", True,
  "An assumption, not a measurement. Expected lifetime is the reciprocal of an observed churn rate, so it "
  "inherits every weakness of that rate - most sharply for young or low-churn segments, where too little time "
  "has passed to observe the churn that will eventually happen.")

m("ltv_to_cac", "LTV to CAC Ratio", "Efficiency",
  "How many dollars of lifetime value each acquisition dollar buys. Three to one or better is the usual benchmark.",
  "Lifetime value divided by customer acquisition cost, at the same scope. LTV here is average first-year ARR "
  "times gross margin divided by the segment's annual logo churn rate; CAC is the average total acquisition cost "
  "per won customer.",
  "ltv / cac", "Lifetime value", "Customer acquisition cost", "ratio",
  "The scopes of LTV and CAC, which must match.",
  "Mismatched scopes - segment LTV over blended CAC is the classic way this metric flatters itself.",
  "segment", "fct_customer_acquisition", True,
  "Treat as directional, not precise, and prefer NRR when the two disagree. Neither input is measured: "
  "CAC depends on how sales cost is allocated (here, evenly across a rep's wins in the month - a documented "
  "choice, not a fact), and LTV is an assumption about churn compounded by an assumed gross margin. Both are "
  "gameable in the same direction. The failure mode is arithmetic, not dishonest: a segment with near-zero "
  "observed churn implies a near-infinite lifetime, so this model caps expected lifetime at 5 years. "
  "Without that cap the same data reported Military at 182x, Utility at 74x and Municipal at 9x - a ranking of "
  "which segment is youngest, not which is most profitable. Capped, it reads Military 15x to Municipal 4x. "
  "Short-tenure segments also understate churn simply because their customers have had less time to leave. "
  "NRR is the more robust read on the same underlying question because it is measured on a fixed cohort of "
  "actual revenue, with nothing assumed.")

m("magic_number", "Magic Number", "Efficiency",
  "How efficiently sales and marketing spend converts into new revenue. Above 0.75 is good.",
  "Net new ARR in a quarter divided by the prior quarter's sales and marketing spend, reflecting the lag between spending and landing.",
  "net_new_arr(q) / sm_spend(q-1)",
  "Net new ARR this quarter", "Sales and marketing spend last quarter", "ratio",
  "All net new ARR including expansion.",
  "Same-quarter spend - the lag is the whole point of the metric.",
  "quarter", "fct_arr_movement", True,
  "The one-quarter lag is a convention, not a measured lead time. With a 120-210 day sales cycle depending on "
  "segment, much of a quarter's spend lands revenue two or three quarters out, so this reads low in a growth "
  "phase and high when spend is cut.")

m("rule_of_40", "Rule of 40", "Efficiency",
  "Growth rate plus profit margin. Forty or above is the benchmark for a healthy software business.",
  "Year-over-year ARR growth percentage added to operating margin percentage.",
  "arr_growth_pct + operating_margin_pct", "N/A", "N/A", "percent",
  "ARR growth and operating margin for the same period.",
  "One-off gains or losses that distort either component.",
  "period", "fct_arr_snapshot", False)

# --------------------------------------------------------------------------
# Product & customer success

m("active_accounts", "Active Accounts", "Product & customer success",
  "Customers who actually used the product this month.",
  "Accounts with at least one usage event in the month, among accounts with live ARR.",
  "count(distinct account_id) where event_count > 0",
  "Accounts with product usage", "N/A", "integer",
  "Any recorded product event from any user at the agency.",
  "Paying accounts with zero usage - deliberately, because that gap is the churn signal.",
  "month", "fct_product_usage")

m("feature_adoption", "Feature Adoption", "Product & customer success",
  "How much of the product a customer actually uses, as a share of what is available.",
  "Distinct features used in the month over the total feature catalogue.",
  "features_used / total_features", "Distinct features used", "Total features available", "percent",
  "Any recorded event against a feature.",
  "Features the account is not licensed for.",
  "account x month", "fct_product_usage")

m("health_score", "Customer Health Score", "Product & customer success",
  "A single 0-100 read on whether a customer is thriving or drifting away.",
  "Weighted blend of seat utilisation (40%), feature breadth (30%) and engagement momentum against the trailing three months (30%).",
  "100 x (0.40 x utilisation + 0.30 x breadth + 0.30 x momentum)",
  "Weighted engagement components", "N/A", "integer",
  "Product usage, seats paid for, and the trailing engagement trend.",
  "Support tickets, survey responses and commercial signals - not currently instrumented.",
  "account x month", "fct_product_usage")

m("nps", "Net Promoter Score", "Product & customer success",
  "How likely customers are to recommend us, on the standard survey scale.",
  "Percentage of promoters (9-10) less percentage of detractors (0-6) from survey responses.",
  "pct_promoters - pct_detractors", "Promoters less detractors", "Survey respondents", "integer",
  "Responses to the relationship survey.",
  "Non-respondents, and transactional survey responses.",
  "period", "not instrumented", False)

# --------------------------------------------------------------------------
# Forecast

m("forecast_new_arr", "Forecast New ARR", "Forecast",
  "How much brand new revenue the scenario expects us to land, month by month.",
  "Assumed inflow per segment times entry-to-won conversion times average ACV, offset forward by the segment cycle, plus expected bookings from what is already in the pipeline.",
  "sum(inflow_g x p_win_g x avg_acv_g) offset by cycle_g, plus weighted current pipeline",
  "Expected new ARR from modelled wins", "N/A", "currency",
  "Both assumed future inflow and the expected value of today's open pipeline.",
  "Expansion on the installed base, which is forecast separately.",
  "month x segment", "forecast engine")

m("forecast_total_arr", "Forecast Total ARR", "Forecast",
  "Where total ARR lands over the horizon under the scenario's assumptions.",
  "Prior month's ending ARR rolled forward by the forecast waterfall.",
  "ending_arr(t-1) + new(t) + expansion(t) - contraction(t) - churn(t)",
  "Prior ARR plus modelled movements", "N/A", "currency",
  "All modelled movement on the installed base plus new business.",
  "Anything outside the horizon.",
  "month", "forecast engine")

m("forecast_bookings", "Forecast Bookings", "Forecast",
  "The value of deals the scenario expects to close each month.",
  "Modelled wins landed on the timeline by segment cycle length, plus expected close of current open pipeline.",
  "sum(expected_wins_g x avg_acv_g) by close month",
  "Expected won deal value", "N/A", "currency",
  "New-business bookings from both assumed inflow and current pipeline.",
  "Renewal bookings, which are modelled through retention rather than acquisition.",
  "month x segment", "forecast engine")

m("forecast_nrr", "Forward NRR", "Forecast",
  "What net revenue retention would be over the horizon if the scenario's assumptions hold.",
  "NRR computed on the forecast waterfall using the scenario's expansion, contraction and churn rates.",
  "(start_arr + forecast_expansion - forecast_contraction - forecast_churn) / start_arr",
  "Forecast retained plus expanded ARR", "Starting installed-base ARR", "percent",
  "Modelled movement on the installed base.", "Forecast new logos.",
  "horizon", "forecast engine")

m("scenario_delta_arr", "Scenario Delta ARR", "Forecast",
  "How much more or less ARR a scenario produces than the base case - what the lever is worth.",
  "Scenario forecast total ARR at horizon end less base-case forecast total ARR at the same point.",
  "scenario_total_arr - base_total_arr",
  "Scenario ARR at horizon", "N/A", "currency",
  "The full effect of every changed lever.",
  "Changes outside the modelled levers.",
  "scenario", "forecast engine")


def main() -> None:
    keys = [r["metric_key"] for r in METRICS]
    dupes = {k for k in keys if keys.count(k) > 1}
    if dupes:
        raise SystemExit(f"duplicate metric_key: {sorted(dupes)}")

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    path = os.path.join(root, "dbt", "gtm_warehouse", "seeds", "metric_definitions.csv")
    with open(path, "w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=COLS, quoting=csv.QUOTE_ALL)
        writer.writeheader()
        writer.writerows(METRICS)

    families: dict[str, int] = {}
    for r in METRICS:
        families[r["metric_family"]] = families.get(r["metric_family"], 0) + 1
    print(f"wrote {len(METRICS)} metrics -> {path}")
    for family, n in sorted(families.items()):
        print(f"  {family:<28} {n:>3}")


if __name__ == "__main__":
    main()
