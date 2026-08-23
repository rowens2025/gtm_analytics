"""Product usage events for live accounts.

Event-shaped (one row per action) so adoption breadth, active users and a health
score have to be modelled rather than read off. Usage ramps for a few months after
go-live, plateaus, and decays in the run-up to churn — so a health score built
downstream actually predicts something.
"""
from __future__ import annotations

import datetime as dt

from . import config
from .util import Warehouse, add_months, choice, month_range, month_start, rng, ts, uniform_int


def build(wh: Warehouse, accounts: dict[str, dict],
          live_windows: list[tuple[str, dt.date, dt.date | None, int]]) -> None:
    tbl = wh.table("raw_product", "usage_events",
                   ["event_id", "account_id", "user_id", "feature", "event_ts", "session_id"])
    end = config.end_date()

    # Cheap global throttle so the table stays a sane size on a serverless DB.
    account_months = sum(
        len(month_range(w[1], w[2] or end)) for w in live_windows
    ) or 1
    per_month_budget = min(90, max(20, config.MAX_USAGE_EVENTS // account_months))

    n = 0
    for account_id, live_from, live_to, seats in live_windows:
        if n >= config.MAX_USAGE_EVENTS:
            break
        ctype = accounts[account_id]["_contract_type"]
        # Larger, more complex agencies use more of the product.
        breadth = {"Military": 6, "State Agency": 5, "Land Management": 4,
                   "Utility": 4, "Municipal": 3}[ctype]
        features = list(config.FEATURES[:breadth])
        user_pool = [f"{account_id}-U{k:02d}" for k in range(1, max(3, min(seats, 40)) + 1)]

        months = month_range(month_start(live_from), live_to or end)
        churned = live_to is not None
        for idx, m in enumerate(months):
            ramp = min(1.0, 0.35 + 0.22 * idx)                     # onboarding ramp
            decay = 1.0
            if churned:
                remaining = len(months) - idx
                if remaining <= 3:
                    decay = 0.25 + 0.25 * remaining                 # disengagement before churn
            count = int(per_month_budget * ramp * decay * float(rng.uniform(0.6, 1.4)))
            days = (add_months(m, 1) - m).days
            for _ in range(count):
                if n >= config.MAX_USAGE_EVENTS:
                    break
                n += 1
                when = m + dt.timedelta(days=uniform_int(0, days - 1))
                if when < live_from or when > end:
                    continue
                tbl.add(event_id=f"EVT-{n:07d}", account_id=account_id,
                        user_id=choice(user_pool), feature=choice(features),
                        event_ts=ts(when, 6, 20), session_id=f"S-{n // 7:07d}")
