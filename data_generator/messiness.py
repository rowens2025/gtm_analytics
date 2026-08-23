"""Make raw look like a real export.

Run last, over the finished tables, so the *simulation* stays clean and only the
*landing* is dirty — which is exactly the split you want: staging's job is to undo
all of this, and every rule here has a matching cast, trim or dedupe upstream in
`models/staging/`.

Applied:
  - mixed date formats in a couple of columns (text, not dates)
  - inconsistent casing in categoricals
  - currency-formatted amounts ("$112,000.00")
  - padded / whitespace-dirty strings
  - a handful of duplicate rows
  - a few zero and negative amounts
  - nulls where a real export leaves them
"""
from __future__ import annotations

import datetime as dt

from .util import Warehouse, chance, choice, rng, uniform_int


DATE_FORMATS = ["%m/%d/%Y", "%d-%b-%Y", "%Y/%m/%d", "%b %d, %Y"]


def _reformat_date(value: str | None) -> str | None:
    """Re-render an ISO date/timestamp in some other human format."""
    if not value:
        return value
    try:
        d = dt.datetime.fromisoformat(value)
    except ValueError:
        return value
    return d.strftime(choice(DATE_FORMATS))


def _messy_case(value: str | None) -> str | None:
    if not value:
        return value
    roll = float(rng.random())
    if roll < 0.34:
        return value.lower()
    if roll < 0.5:
        return value.upper()
    if roll < 0.62:
        return f"  {value} "
    return value


def _currency(value: str | None) -> str | None:
    if not value:
        return value
    try:
        n = float(value)
    except ValueError:
        return value
    return f"${n:,.2f}"


def apply(wh: Warehouse) -> dict[str, int]:
    counts: dict[str, int] = {}

    def bump(k: str, n: int = 1) -> None:
        counts[k] = counts.get(k, 0) + n

    # --- Salesforce: CloseDate lands as free text in mixed formats -----------
    opp = wh.get("raw_salesforce.opportunity")
    i_close = opp.columns.index("CloseDate")
    i_amount = opp.columns.index("Amount")
    i_type = opp.columns.index("Type")
    i_stage = opp.columns.index("StageName")
    for row in opp.rows:
        if row[i_close] and chance(0.45):
            row[i_close] = _reformat_date(row[i_close])
            bump("opportunity.CloseDate reformatted")
        if chance(0.12):
            row[i_amount] = _currency(row[i_amount])
            bump("opportunity.Amount as currency text")
        if chance(0.08):
            row[i_type] = _messy_case(row[i_type])
            bump("opportunity.Type casing")
        if chance(0.05):
            row[i_stage] = _messy_case(row[i_stage])
            bump("opportunity.StageName casing")
        # A few junk amounts that staging has to filter.
        if chance(0.006):
            row[i_amount] = choice(["0", "-15000", ""])
            bump("opportunity.Amount junk")

    # --- Accounts: casing drift on the categorical dimensions ---------------
    acct = wh.get("raw_salesforce.account")
    for col in ("Contract_Type__c", "Funding_Source__c", "Segment__c", "Region__c"):
        idx = acct.columns.index(col)
        for row in acct.rows:
            if chance(0.07):
                row[idx] = _messy_case(row[idx])
                bump(f"account.{col} casing")
    i_name = acct.columns.index("Name")
    for row in acct.rows:
        if chance(0.04):
            row[i_name] = f" {row[i_name]}  "
            bump("account.Name whitespace")

    # --- Marketing: snake_case source, nullable emails, text dates ----------
    leads = wh.get("raw_marketing.leads")
    i_created = leads.columns.index("created_at")
    i_email = leads.columns.index("email")
    i_source = leads.columns.index("source")
    for row in leads.rows:
        if chance(0.30):
            row[i_created] = _reformat_date(row[i_created])
            bump("leads.created_at reformatted")
        if chance(0.03):
            row[i_email] = None
            bump("leads.email null")
        if chance(0.09):
            row[i_source] = _messy_case(row[i_source])
            bump("leads.source casing")

    # --- Billing: currency-formatted amounts --------------------------------
    li = wh.get("raw_billing.subscription_line_items")
    i_monthly = li.columns.index("monthly_amount")
    for row in li.rows:
        if chance(0.10):
            row[i_monthly] = _currency(row[i_monthly])
            bump("line_items.monthly_amount as currency text")

    # --- Duplicate rows, the classic export artefact ------------------------
    for qualified, rate in (
        ("raw_salesforce.opportunity_field_history", 0.004),
        ("raw_marketing.campaign_members", 0.004),
        ("raw_billing.subscription_line_items", 0.002),
        ("raw_product.usage_events", 0.001),
    ):
        tbl = wh.get(qualified)
        dupes = [list(r) for r in tbl.rows if chance(rate)]
        tbl.rows.extend(dupes)
        if dupes:
            bump(f"{qualified} duplicate rows", len(dupes))

    return counts
