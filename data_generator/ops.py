"""Sales ops inputs: rep quotas and monthly sales & marketing spend.

These are what turn raw bookings into the efficiency metrics — quota attainment,
pipeline coverage, CAC, CAC payback, magic number.
"""
from __future__ import annotations

import datetime as dt

from . import config
from .util import Warehouse, add_months, fiscal_quarter, month_range, month_start, rng


QUOTA_BY_TEAM = {
    "Federal & Defense": 1_400_000,
    "Enterprise Public Sector": 900_000,
    "Regional Government": 600_000,
}


def build_quotas(wh: Warehouse, users: list[dict]) -> None:
    tbl = wh.table("raw_ops", "quotas",
                   ["quota_id", "rep_id", "fiscal_period", "period_start", "period_end",
                    "quota_amount"])
    start, end = config.start_date(), config.end_date()
    quarters: list[tuple[str, dt.date, dt.date]] = []
    cur = month_start(start)
    while cur <= end:
        # Fiscal quarters start in Jul/Oct/Jan/Apr.
        if cur.month in (1, 4, 7, 10):
            quarters.append((fiscal_quarter(cur), cur, add_months(cur, 3) - dt.timedelta(days=1)))
        cur = add_months(cur, 1)

    n = 0
    for u in users:
        if not u["IsActive"]:
            continue
        base = QUOTA_BY_TEAM[u["Team"]] / 4.0
        for period, p_start, p_end in quarters:
            n += 1
            # Quotas creep upward as the company scales.
            growth = 1.0 + 0.03 * quarters.index((period, p_start, p_end))
            tbl.add(quota_id=f"Q-{n:05d}", rep_id=u["Id"], fiscal_period=period,
                    period_start=p_start, period_end=p_end,
                    quota_amount=round(base * growth * float(rng.uniform(0.9, 1.15)), 2))


def build_sales_expense(wh: Warehouse, wins: list[dict]) -> None:
    """S&M spend per month, loosely tracking (and leading) bookings so CAC,
    payback and the magic number land in believable ranges."""
    tbl = wh.table("raw_ops", "sales_expense_monthly",
                   ["expense_month", "sales_expense", "marketing_expense", "headcount"])
    start, end = config.start_date(), config.end_date()
    bookings: dict[dt.date, float] = {}
    for w in wins:
        m = month_start(w["close_date"])
        bookings[m] = bookings.get(m, 0.0) + w["acv"]

    months = month_range(start, end)
    for i, m in enumerate(months):
        # Spend leads bookings by a quarter, at roughly 55-70 cents per new ARR dollar.
        ahead = months[min(i + 3, len(months) - 1)]
        target = bookings.get(ahead, 0.0) or (sum(bookings.values()) / max(len(months), 1))
        sales = target * float(rng.uniform(0.34, 0.46)) + 180_000
        marketing = target * float(rng.uniform(0.16, 0.26)) + 95_000
        tbl.add(expense_month=m, sales_expense=round(sales, 2),
                marketing_expense=round(marketing, 2),
                headcount=int(38 + i * 0.9 + float(rng.uniform(-2, 2))))
