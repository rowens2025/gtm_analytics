"""Generation parameters.

Every statistical signal the warehouse is later supposed to *discover* is declared
here and nowhere else: per-contract-type win rates, cycle lengths, ACV bands,
expansion and churn rates, the foothold uplift, and lead-source quality. Nothing
downstream hard-codes these numbers — dbt measures them back out of the data, and
the forecast engine reads the measured values as its defaults.
"""
from __future__ import annotations

import datetime as dt
import os

# ---------------------------------------------------------------------------
# Reproducibility & horizon

SEED = int(os.environ.get("GTM_SEED", "42"))
MONTHS_OF_HISTORY = int(os.environ.get("GTM_MONTHS", "24"))


def end_date() -> dt.date:
    v = os.environ.get("GTM_END_DATE", "").strip()
    if v:
        return dt.date.fromisoformat(v)
    return dt.date.today()


def start_date() -> dt.date:
    end = end_date()
    # Rewind MONTHS_OF_HISTORY months, then snap to the 1st.
    y, m = end.year, end.month - MONTHS_OF_HISTORY
    while m <= 0:
        m += 12
        y -= 1
    return dt.date(y, m, 1)


# ---------------------------------------------------------------------------
# Volumes

# The addressable map, not the customer list: most jurisdictions never become an
# account, which is what keeps "is a neighbour already live?" a real question.
N_JURISDICTIONS = 2400
N_ACCOUNTS = 800
# Customers the company already had on day one of the window. Without an
# installed base at t0 there is no starting cohort for NRR, and "has a foothold"
# would just be a proxy for "arrived late".
N_LEGACY_CUSTOMERS = 130
LEGACY_LOOKBACK_MONTHS = 18
N_REPS = 40
N_LEADS = 20000
N_CAMPAIGNS = 48
# Usage events are sampled per live account-day; this caps the total.
MAX_USAGE_EVENTS = 300_000


# ---------------------------------------------------------------------------
# Contract types — the first-class dimension. Genuinely different economics so
# the analytics have something to say.
#
#   win            probability an opportunity entering at Prospecting is won
#   cycle          mean days from opportunity creation to close
#   acv            (low, high) annual contract value band for a new-business win
#   expansion      monthly expansion as a share of installed ARR
#   contraction    monthly contraction as a share of installed ARR
#   churn          monthly probability an installed account churns outright
#   foothold_mult  win-rate multiplier when neighbouring jurisdictions are live
#
# Expansion and contraction are *rates on ARR*, not event probabilities: an
# account that expands does so in a chunk (a module added, seats stepped up), so
# the generator fires an event with probability EXPANSION_EVENT_P and sizes it at
# rate / EXPANSION_EVENT_P. Over a year those compound into the segment NRR the
# marts later measure (military expansion-led, municipal churn-exposed).

CONTRACT_TYPES: dict[str, dict] = {
    "Municipal": dict(
        win=0.10, cycle=120, acv=(80_000, 150_000),
        expansion=0.008, churn=0.009, contraction=0.006, foothold_mult=1.5,
        segment="Local", weight=0.40,
    ),
    "Military": dict(
        win=0.15, cycle=210, acv=(250_000, 500_000),
        expansion=0.020, churn=0.003, contraction=0.003, foothold_mult=1.2,
        segment="Federal", weight=0.12,
    ),
    "Land Management": dict(
        win=0.12, cycle=150, acv=(120_000, 220_000),
        expansion=0.012, churn=0.006, contraction=0.005, foothold_mult=1.5,
        segment="State", weight=0.16,
    ),
    "State Agency": dict(
        win=0.11, cycle=180, acv=(200_000, 400_000),
        expansion=0.015, churn=0.005, contraction=0.004, foothold_mult=1.2,
        segment="State", weight=0.18,
    ),
    "Utility": dict(
        win=0.09, cycle=140, acv=(100_000, 180_000),
        expansion=0.010, churn=0.007, contraction=0.006, foothold_mult=1.2,
        segment="County", weight=0.14,
    ),
}

# How often an installed account has *any* movement in a month. The size of the
# move is then rate / event_p, so the annual rates above still hold.
EXPANSION_EVENT_P = 0.06
CONTRACTION_EVENT_P = 0.04

# Share of leads that sit in a jurisdiction adjacent to a live customer. The
# generator does not force this — it emerges from the geography — but the target
# keeps the clusters dense enough that both cells have sample size.
TARGET_FOOTHOLD_SHARE = 0.25

# ---------------------------------------------------------------------------
# The opportunity stage ladder. Per-stage pass-through rates compound to roughly
# the contract type's `win` above; the generator rescales them per segment so the
# product matches exactly.

STAGES = [
    "Prospecting",
    "Qualification",
    "RFP/Proposal",
    "Pilot",
    "Legal/Procurement",
    "Closed Won",
]
CLOSED_LOST = "Closed Lost"

# Baseline pass-through out of each stage (product ≈ 0.120).
STAGE_PASS = {
    "Prospecting": 0.70,
    "Qualification": 0.60,
    "RFP/Proposal": 0.55,
    "Pilot": 0.65,
    "Legal/Procurement": 0.80,
}

# Share of the total cycle spent in each stage (sums to 1.0).
STAGE_DWELL_SHARE = {
    "Prospecting": 0.12,
    "Qualification": 0.18,
    "RFP/Proposal": 0.30,
    "Pilot": 0.24,
    "Legal/Procurement": 0.16,
}

# ---------------------------------------------------------------------------
# Marketing

LEAD_SOURCES = {
    #                quality  cost_per_lead  share
    "Referral":   dict(quality=1.55, cpl=180,  share=0.14),
    "Conference": dict(quality=1.25, cpl=620,  share=0.20),
    "Webinar":    dict(quality=1.00, cpl=310,  share=0.22),
    "Content":    dict(quality=0.90, cpl=240,  share=0.24),
    "Outbound":   dict(quality=0.65, cpl=145,  share=0.20),
}

CHANNELS = ["Paid Search", "Paid Social", "Events", "Content Syndication", "Email"]

# Upstream funnel, before an opportunity exists.
LEAD_TO_MQL = 0.42
MQL_TO_SQL = 0.55
SQL_TO_OPP = 0.72

PROCUREMENT_TYPES = ["RFP", "Sole-Source", "Pilot"]

# ---------------------------------------------------------------------------
# Product

PRODUCTS = [
    # code,          name,                 list_price (monthly, per account), is_addon
    ("CORE",         "Core Platform",      6_500,  False),
    ("ANALYTICS",    "Analytics Add-on",   2_400,  True),
    ("ALERTS",       "Alerts Add-on",      1_800,  True),
    ("INTEGRATIONS", "Integrations",       2_100,  True),
    ("SUPPORT",      "Premium Support",    1_200,  True),
]

FEATURES = ["Reports", "Dashboards", "Records", "Workflows", "Alerts", "Exports"]

# ---------------------------------------------------------------------------
# Geography & org

REGIONS = ["West", "Mountain", "Midwest", "South", "Northeast", "Pacific"]

STATES_BY_REGION = {
    "West": ["CA", "NV", "AZ"],
    "Mountain": ["CO", "UT", "MT", "ID", "WY"],
    "Midwest": ["IL", "OH", "MI", "MN", "WI", "MO"],
    "South": ["TX", "GA", "FL", "NC", "TN", "AL"],
    "Northeast": ["NY", "MA", "PA", "NJ", "CT"],
    "Pacific": ["WA", "OR", "AK", "HI"],
}

SALES_TEAMS = ["Enterprise Public Sector", "Regional Government", "Federal & Defense"]

FUNDING_SOURCES = ["Budget", "Grant"]

CONTACT_ROLES = ["Champion", "Economic Buyer", "Technical", "End User"]

# Government fiscal-year seasonality: state/local years end 30 Jun, federal
# 30 Sep. Deals bunch into the closing months as budget must be spent.
CLOSE_MONTH_WEIGHT = {
    1: 0.75, 2: 0.80, 3: 0.95, 4: 1.05, 5: 1.25, 6: 1.85,
    7: 0.70, 8: 1.05, 9: 1.70, 10: 0.80, 11: 0.85, 12: 1.15,
}

# ---------------------------------------------------------------------------
# Raw schemas, in load order.

RAW_SCHEMAS = [
    "raw_geo",
    "raw_salesforce",
    "raw_marketing",
    "raw_billing",
    "raw_product",
    "raw_ops",
]
