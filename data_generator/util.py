"""Small shared helpers: the seeded RNG, date maths, and the table collector.

Raw tables are collected as `Table(schema, name, columns, rows)` where every value
is a string or None — raw is a landing zone, so it lands as text and staging does
the casting. That is also what makes the messiness in `messiness.py` possible
(text dates, "$1,200.00" amounts, mixed casing).
"""
from __future__ import annotations

import datetime as dt
import random
from dataclasses import dataclass, field
from typing import Any, Iterable

import numpy as np
from faker import Faker

from . import config


# ---------------------------------------------------------------------------
# Seeded randomness. One module-level RNG so a given SEED always yields the same
# warehouse.

random.seed(config.SEED)
np.random.seed(config.SEED)
Faker.seed(config.SEED)
fake = Faker("en_US")
rng = np.random.default_rng(config.SEED)


def choice(seq, weights=None):
    if weights is None:
        return seq[int(rng.integers(0, len(seq)))]
    w = np.asarray(weights, dtype=float)
    w = w / w.sum()
    return seq[int(rng.choice(len(seq), p=w))]


def chance(p: float) -> bool:
    return bool(rng.random() < p)


def uniform_int(lo: int, hi: int) -> int:
    return int(rng.integers(lo, hi + 1))


def lognormal_days(mean_days: float, sigma: float = 0.45) -> int:
    """A right-skewed duration — most deals near the mean, a long tail of slow
    ones, which is how procurement actually behaves."""
    mu = np.log(max(mean_days, 1)) - (sigma**2) / 2
    return max(1, int(rng.lognormal(mu, sigma)))


# ---------------------------------------------------------------------------
# Dates

def add_months(d: dt.date, n: int) -> dt.date:
    y, m = d.year, d.month + n
    while m > 12:
        m -= 12
        y += 1
    while m <= 0:
        m += 12
        y -= 1
    day = min(d.day, [31, 29 if y % 4 == 0 and (y % 100 != 0 or y % 400 == 0) else 28,
                      31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1])
    return dt.date(y, m, day)


def month_start(d: dt.date) -> dt.date:
    return dt.date(d.year, d.month, 1)


def month_range(first: dt.date, last: dt.date) -> list[dt.date]:
    out, cur = [], month_start(first)
    stop = month_start(last)
    while cur <= stop:
        out.append(cur)
        cur = add_months(cur, 1)
    return out


def random_date(a: dt.date, b: dt.date) -> dt.date:
    span = (b - a).days
    if span <= 0:
        return a
    return a + dt.timedelta(days=uniform_int(0, span))


def fiscal_year(d: dt.date) -> str:
    """State/local fiscal years run July–June. FY2026 ends 30 Jun 2026."""
    return f"FY{d.year + 1 if d.month >= 7 else d.year}"


def fiscal_quarter(d: dt.date) -> str:
    fy = d.year + 1 if d.month >= 7 else d.year
    q = ((d.month - 7) % 12) // 3 + 1
    return f"FY{fy}-Q{q}"


def iso(d: dt.date | dt.datetime | None) -> str | None:
    if d is None:
        return None
    if isinstance(d, dt.datetime):
        return d.strftime("%Y-%m-%d %H:%M:%S")
    return d.isoformat()


def ts(d: dt.date, hour_lo: int = 8, hour_hi: int = 18) -> str:
    """A date given a plausible business-hours timestamp."""
    return dt.datetime(
        d.year, d.month, d.day, uniform_int(hour_lo, hour_hi), uniform_int(0, 59), uniform_int(0, 59)
    ).strftime("%Y-%m-%d %H:%M:%S")


# ---------------------------------------------------------------------------
# Table collector

@dataclass
class Table:
    schema: str
    name: str
    columns: list[str]
    rows: list[list[Any]] = field(default_factory=list)

    @property
    def qualified(self) -> str:
        return f"{self.schema}.{self.name}"

    def add(self, **values) -> None:
        self.rows.append([_as_text(values.get(c)) for c in self.columns])

    def extend(self, dicts: Iterable[dict]) -> None:
        for d in dicts:
            self.add(**d)

    def __len__(self) -> int:
        return len(self.rows)


def _as_text(v: Any) -> str | None:
    if v is None:
        return None
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (dt.datetime,)):
        return v.strftime("%Y-%m-%d %H:%M:%S")
    if isinstance(v, dt.date):
        return v.isoformat()
    if isinstance(v, float):
        return f"{v:.2f}"
    return str(v)


class Warehouse:
    """Everything the generator produces, keyed by schema.table."""

    def __init__(self) -> None:
        self.tables: dict[str, Table] = {}

    def table(self, schema: str, name: str, columns: list[str]) -> Table:
        t = Table(schema, name, columns)
        self.tables[t.qualified] = t
        return t

    def get(self, qualified: str) -> Table:
        return self.tables[qualified]

    def summary(self) -> str:
        width = max(len(k) for k in self.tables)
        lines = [f"  {k.ljust(width)}  {len(t):>8,} rows" for k, t in self.tables.items()]
        return "\n".join(lines)
