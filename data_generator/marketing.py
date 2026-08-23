"""Marketing platform export: campaigns, campaign membership, and daily ad spend.

Membership is deliberately many-to-one — a lead can touch two or three campaigns —
so first-touch and last-touch attribution give genuinely different answers and the
choice has to be documented rather than assumed.
"""
from __future__ import annotations

import datetime as dt

from . import config
from .util import (Warehouse, add_months, chance, choice, month_range, month_start, rng, ts,
                   uniform_int)


CAMPAIGN_THEMES = [
    "Permitting Modernization", "311 Service Requests", "Asset Inventory", "Grant Readiness",
    "Records Retention", "Inspections Workflow", "Budget Season", "Interagency Data Sharing",
    "Licensing Renewals", "Field Operations", "Public Reporting", "Procurement Readiness",
]


def build_campaigns(wh: Warehouse) -> list[dict]:
    tbl = wh.table("raw_marketing", "campaigns",
                   ["campaign_id", "campaign_name", "channel", "spend", "start_date", "end_date",
                    "target_segment"])
    start, end = config.start_date(), config.end_date()
    months = month_range(start, end)
    campaigns: list[dict] = []
    for i in range(config.N_CAMPAIGNS):
        launch = choice(months)
        length = uniform_int(1, 4)
        finish = min(add_months(launch, length), end)
        channel = choice(config.CHANNELS)
        spend = float(rng.uniform(8_000, 95_000))
        c = {
            "campaign_id": f"CMP-{i + 1:03d}",
            "campaign_name": f"{choice(CAMPAIGN_THEMES)} {launch.year} Q{(launch.month - 1) // 3 + 1}",
            "channel": channel,
            "spend": round(spend, 2),
            "start_date": launch,
            "end_date": finish,
            "target_segment": choice(list(config.CONTRACT_TYPES) + ["All"]),
        }
        campaigns.append(c)
        tbl.add(**c)
    return campaigns


def build_members(wh: Warehouse, campaigns: list[dict], leads: list[dict]) -> None:
    tbl = wh.table("raw_marketing", "campaign_members",
                   ["member_id", "campaign_id", "lead_id", "joined_at", "touch_type"])
    n = 0
    for lead in leads:
        created = lead["created_at"]
        # Campaigns that were running in the 90 days before the lead appeared.
        window = [c for c in campaigns
                  if c["start_date"] <= created and c["end_date"] >= created - dt.timedelta(days=90)]
        if not window:
            window = campaigns
        touches = uniform_int(1, 3)
        picked = [window[int(i)] for i in rng.permutation(len(window))[:touches]]
        picked.sort(key=lambda c: c["start_date"])
        for k, c in enumerate(picked):
            n += 1
            joined = created - dt.timedelta(days=uniform_int(0, 75))
            tbl.add(member_id=f"CM-{n:06d}", campaign_id=c["campaign_id"], lead_id=lead["lead_id"],
                    joined_at=ts(max(joined, c["start_date"])),
                    touch_type="first" if k == 0 else ("last" if k == len(picked) - 1 else "mid"))


def build_ad_spend(wh: Warehouse) -> None:
    tbl = wh.table("raw_marketing", "ad_spend_daily",
                   ["spend_date", "channel", "spend", "impressions", "clicks"])
    start, end = config.start_date(), config.end_date()
    day = start
    while day <= end:
        for channel in config.CHANNELS:
            base = {"Paid Search": 1400, "Paid Social": 900, "Events": 2100,
                    "Content Syndication": 700, "Email": 260}[channel]
            season = config.CLOSE_MONTH_WEIGHT[day.month] * 0.5 + 0.6
            spend = base * season * float(rng.uniform(0.55, 1.6))
            if channel == "Events" and day.weekday() >= 5:
                spend *= 0.2
            impressions = int(spend * float(rng.uniform(18, 46)))
            tbl.add(spend_date=day, channel=channel, spend=round(spend, 2),
                    impressions=impressions, clicks=int(impressions * float(rng.uniform(0.004, 0.021))))
        day += dt.timedelta(days=1)
