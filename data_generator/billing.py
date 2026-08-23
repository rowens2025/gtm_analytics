"""Subscriptions and effective-dated line items — where ARR actually comes from.

A won deal starts a subscription with one line item per module. From then on the
account is walked month by month and, at the per-contract-type rates declared in
`config`, it may expand (a module added or seats increased), contract (seats cut),
churn (everything ends), or come back later. Each of those is expressed the way a
billing system expresses it: **end the old line item, start a new one**. No
`valid_from`/`valid_to` — dbt derives the history from these effective dates.

Expansion and renewal also produce real Salesforce opportunities, so bookings in
the CRM and ARR in billing tell the same story.
"""
from __future__ import annotations

import datetime as dt

from . import config
from .util import (Warehouse, add_months, chance, choice, month_start, month_range, rng, ts,
                   uniform_int)


CORE_SHARE = 0.62  # of ACV; the rest is split across whatever add-ons were sold


def _split_acv(acv: int, modules: list[str]) -> dict[str, float]:
    addons = [m for m in modules if m != "CORE"]
    out = {"CORE": acv * (CORE_SHARE if addons else 1.0)}
    if addons:
        each = acv * (1 - CORE_SHARE) / len(addons)
        for m in addons:
            out[m] = each
    return out


def _seats(annual_amount: float) -> int:
    return max(5, int(round(annual_amount / 3_200.0)))


def build(wh: Warehouse, accounts: dict[str, dict], users: list[dict], wins: list[dict],
          sim: dict) -> dict:
    prod_tbl = wh.table("raw_billing", "products",
                        ["product_code", "product_name", "list_price", "is_addon"])
    for code, name, price, is_addon in config.PRODUCTS:
        prod_tbl.add(product_code=code, product_name=name, list_price=price, is_addon=is_addon)

    sub_tbl = wh.table("raw_billing", "subscriptions",
                       ["subscription_id", "account_id", "start_date", "end_date", "status",
                        "billing_frequency", "auto_renew"])
    li_tbl = wh.table("raw_billing", "subscription_line_items",
                      ["line_id", "subscription_id", "account_id", "product_code", "seats",
                       "monthly_amount", "effective_date", "end_date", "change_reason"])

    end = config.end_date()
    hist_tbl = sim["hist_table"]
    opps: list[dict] = sim["opportunities"]
    hist_n = sim["hist_counter"]
    sub_n = 0
    line_n = 0
    exp_opp_n = 0

    addon_codes = [p[0] for p in config.PRODUCTS if p[3]]
    # (account_id, live_from, live_to|None, approx seats) — drives usage events.
    live_windows: list[tuple[str, dt.date, dt.date | None, int]] = []

    # Every line item ever created, active or superseded — this is what lands.
    all_lines: list[dict] = []

    def new_line(sub_id: str, account_id: str, code: str, annual: float, eff: dt.date,
                 reason: str) -> dict:
        nonlocal line_n
        line_n += 1
        line = {
            "line_id": f"LI-{line_n + 5000:05d}",
            "subscription_id": sub_id,
            "account_id": account_id,
            "product_code": code,
            "seats": _seats(annual),
            "monthly_amount": round(annual / 12.0, 2),
            "effective_date": eff,
            "end_date": None,
            "change_reason": reason,
            "_annual": annual,
        }
        all_lines.append(line)
        return line

    def close_won_opp(account_id: str, rep_id: str, amount: float, when: dt.date, kind: str,
                      modules: list[str], won: bool = True) -> None:
        """A CRM record for an expansion / renewal event, with a short history."""
        nonlocal exp_opp_n, hist_n
        exp_opp_n += 1
        oid = f"OPP-{90000 + exp_opp_n:05d}"
        created = when - dt.timedelta(days=uniform_int(21, 75))
        acct = accounts[account_id]
        opps.append({
            "Id": oid,
            "AccountId": account_id,
            "OwnerId": rep_id,
            "Name": f"{acct['Name']} — {kind} {when.year}",
            "StageName": "Closed Won" if won else config.CLOSED_LOST,
            "Amount": int(round(amount)),
            "Product_Modules__c": ";".join(modules),
            "Type": kind,
            "LeadSource": "Existing Customer",
            "Procurement_Type__c": "Sole-Source" if kind == "Expansion" else "Renewal",
            "CreatedDate": created,
            "CloseDate": when,
            "IsWon": won,
            "IsClosed": True,
            "Fiscal_Year__c": None,
        })
        ladder = [("Prospecting", "Qualification"), ("Qualification", "Legal/Procurement"),
                  ("Legal/Procurement", "Closed Won" if won else config.CLOSED_LOST)]
        span = max(1, (when - created).days)
        for k, (old, new) in enumerate(ladder):
            hist_n += 1
            hist_tbl.add(Id=f"OFH-{hist_n:06d}", OpportunityId=oid, Field="StageName",
                         OldValue=old, NewValue=new,
                         CreatedDate=ts(created + dt.timedelta(days=int(span * (k + 1) / 3))))

    # -----------------------------------------------------------------------
    for win in wins:
        aid = win["account_id"]
        ctype = win["contract_type"]
        spec = config.CONTRACT_TYPES[ctype]
        rep_id = win["rep_id"]
        go_live = win["close_date"]

        sub_n += 1
        sub_id = f"SUB-{sub_n + 900:04d}"
        live: list[dict] = []
        for code, annual in _split_acv(win["acv"], win["modules"]).items():
            live.append(new_line(sub_id, aid, code, annual, go_live, "New Business"))

        sub_status = "Active"
        sub_end: dt.date | None = None
        churn_month: dt.date | None = None

        months = month_range(add_months(month_start(go_live), 1), end)
        for m in months:
            renewal_due = (m.month == go_live.month and m.year > go_live.year)

            # Renewal decision first — a lost renewal is how most gov churn happens.
            if renewal_due:
                current_arr = sum(l["_annual"] for l in live)
                renew_loss = spec["churn"] * 2.5
                if chance(renew_loss):
                    close_won_opp(aid, rep_id, current_arr, m, "Renewal",
                                  [l["product_code"] for l in live], won=False)
                    for l in live:
                        l["end_date"] = m
                    sub_status, sub_end, churn_month = "Cancelled", m, m
                    break
                close_won_opp(aid, rep_id, current_arr, m, "Renewal",
                              [l["product_code"] for l in live], won=True)

            if chance(spec["churn"]):
                for l in live:
                    l["end_date"] = m
                sub_status, sub_end, churn_month = "Cancelled", m, m
                break

            # Contraction: a seat cut or a dropped add-on, sized so the expected
            # monthly shrink equals the segment's contraction rate.
            if chance(config.CONTRACTION_EVENT_P):
                arr = sum(l["_annual"] for l in live)
                share = (spec["contraction"] / config.CONTRACTION_EVENT_P) * float(rng.uniform(0.5, 1.5))
                shrink = min(arr * 0.6, arr * share)
                addons = [l for l in live if l["product_code"] != "CORE"]
                if addons and chance(0.40):
                    drop = min(addons, key=lambda l: abs(l["_annual"] - shrink))
                    drop["end_date"] = m
                    live = [l for l in live if l is not drop]
                else:
                    target = max(live, key=lambda l: l["_annual"])
                    cut = min(0.45, shrink / max(target["_annual"], 1.0))
                    target["end_date"] = m
                    replacement = new_line(sub_id, aid, target["product_code"],
                                           target["_annual"] * (1 - cut), m, "Seat Reduction")
                    live = [l for l in live if l is not target] + [replacement]
                continue

            # Expansion: a module added or seats stepped up.
            if chance(config.EXPANSION_EVENT_P):
                arr = sum(l["_annual"] for l in live)
                share = (spec["expansion"] / config.EXPANSION_EVENT_P) * float(rng.uniform(0.5, 1.5))
                delta = arr * share
                owned = {l["product_code"] for l in live}
                available = [c for c in addon_codes if c not in owned]
                if available and chance(0.55):
                    code = choice(available)
                    live.append(new_line(sub_id, aid, code, delta, m, "Module Added"))
                    close_won_opp(aid, rep_id, delta, m, "Expansion", [code])
                else:
                    target = max(live, key=lambda l: l["_annual"])
                    target["end_date"] = m
                    replacement = new_line(sub_id, aid, target["product_code"],
                                           target["_annual"] + delta, m, "Seat Increase")
                    live = [l for l in live if l is not target] + [replacement]
                    close_won_opp(aid, rep_id, delta, m, "Expansion", [target["product_code"]])

        live_windows.append((aid, go_live, sub_end, sum(l["seats"] for l in live)))
        sub_tbl.add(subscription_id=sub_id, account_id=aid, start_date=go_live,
                    end_date=sub_end, status=sub_status,
                    billing_frequency=choice(["Annual", "Monthly"], [0.8, 0.2]),
                    auto_renew=chance(0.85))

        # A churned agency occasionally comes back — the reactivation bucket.
        if churn_month is not None and chance(0.09):
            back = add_months(churn_month, uniform_int(3, 8))
            if back < end:
                sub_n += 1
                sub2 = f"SUB-{sub_n + 900:04d}"
                annual = win["acv"] * float(rng.uniform(0.7, 1.1))
                reactivated = new_line(sub2, aid, "CORE", annual, back, "Reactivation")
                sub_tbl.add(subscription_id=sub2, account_id=aid, start_date=back, end_date=None,
                            status="Active", billing_frequency="Annual", auto_renew=True)
                close_won_opp(aid, rep_id, annual, back, "New Business", ["CORE"])
                live_windows.append((aid, back, None, reactivated["seats"]))

    for l in all_lines:
        li_tbl.add(line_id=l["line_id"], subscription_id=l["subscription_id"],
                   account_id=l["account_id"], product_code=l["product_code"], seats=l["seats"],
                   monthly_amount=l["monthly_amount"], effective_date=l["effective_date"],
                   end_date=l["end_date"], change_reason=l["change_reason"])

    sim["hist_counter"] = hist_n
    return {"subscriptions": sub_n, "line_items": len(li_tbl), "live_windows": live_windows}
