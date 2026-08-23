"""The funnel simulation — leads, opportunities, and the stage-change log.

Everything is simulated **in date order** so the foothold signal is honest: when a
lead is created we only count neighbouring jurisdictions that had already gone
live by that date. A deal won in month 14 cannot influence a lead created in
month 3.

Per opportunity the target win probability is

    p_win = base_win[contract_type]
            x foothold_mult[contract_type]   (only when a neighbour is live)
            x source_win_mult[lead_source]
            x stakeholder_mult                (champion / economic buyer present)

and the five stage pass-through rates are rescaled so their product equals it
exactly. That way `p_win_from_stage` and the measured foothold uplift fall out of
the stage history rather than being asserted anywhere downstream.
"""
from __future__ import annotations

import datetime as dt
import heapq

import numpy as np

from . import config
from .util import (Warehouse, add_months, chance, choice, iso, lognormal_days, month_start,
                   random_date, rng, ts, uniform_int)


BASE_PRODUCT = np.prod([config.STAGE_PASS[s] for s in config.STAGES[:-1]])


def _stage_rates(target_win: float) -> dict[str, float]:
    """Rescale the ladder so the compounded pass-through equals target_win.

    Solved by bisection rather than a closed-form scale because individual stage
    rates are capped at 0.97 — a naive scale would silently under-deliver on the
    highest-probability deals, which are exactly the footholded ones, and quietly
    flatten the uplift the project is meant to measure.
    """
    def product(scale: float) -> tuple[float, dict[str, float]]:
        rates = {s: float(min(0.97, config.STAGE_PASS[s] * scale)) for s in config.STAGE_PASS}
        p = 1.0
        for v in rates.values():
            p *= v
        return p, rates

    lo, hi = 0.05, 20.0
    rates = product(1.0)[1]
    for _ in range(48):
        mid = (lo + hi) / 2
        p, rates = product(mid)
        if p < target_win:
            lo = mid
        else:
            hi = mid
    return rates


def _pick_rep(users: list[dict], region: str, contract_type: str) -> dict:
    if contract_type == "Military":
        pool = [u for u in users if u["Team"] == "Federal & Defense" and u["IsActive"]]
    else:
        pool = [u for u in users if u["Region"] == region and u["IsActive"]]
    if not pool:
        pool = [u for u in users if u["IsActive"]]
    return choice(pool)


def _procurement_type(contract_type: str) -> str:
    if contract_type == "Military":
        return choice(config.PROCUREMENT_TYPES, [0.35, 0.50, 0.15])
    if contract_type in ("State Agency", "Land Management"):
        return choice(config.PROCUREMENT_TYPES, [0.60, 0.22, 0.18])
    return choice(config.PROCUREMENT_TYPES, [0.55, 0.20, 0.25])


def _modules(contract_type: str) -> list[str]:
    mods = ["CORE"]
    addons = [p[0] for p in config.PRODUCTS if p[3]]
    n = uniform_int(0, 2) if contract_type in ("Municipal", "Utility") else uniform_int(1, 3)
    for code in list(rng.permutation(addons))[:n]:
        mods.append(str(code))
    return mods


def _acv(contract_type: str, tier: str) -> int:
    lo, hi = config.CONTRACT_TYPES[contract_type]["acv"]
    base = float(rng.uniform(lo, hi))
    base *= {"Tier 1": 1.18, "Tier 2": 1.0, "Tier 3": 0.86}[tier]
    return int(round(base / 1000.0) * 1000)


def run(wh: Warehouse, accounts: dict[str, dict], users: list[dict], geo: dict,
        contacts_by_account: dict[str, list[str]]) -> dict:
    start, end = config.start_date(), config.end_date()
    neighbors = geo["neighbors"]

    leads_tbl = wh.table(
        "raw_marketing", "leads",
        ["lead_id", "email", "first_name", "last_name", "source", "contract_type", "account_id",
         "jurisdiction_id", "created_at", "mql_at", "sql_at", "converted_opportunity_id", "status"],
    )
    opp_tbl = wh.table(
        "raw_salesforce", "opportunity",
        ["Id", "AccountId", "OwnerId", "Name", "StageName", "Amount", "Product_Modules__c", "Type",
         "LeadSource", "Procurement_Type__c", "CreatedDate", "CloseDate", "IsWon", "IsClosed",
         "Fiscal_Year__c"],
    )
    hist_tbl = wh.table(
        "raw_salesforce", "opportunity_field_history",
        ["Id", "OpportunityId", "Field", "OldValue", "NewValue", "CreatedDate"],
    )
    role_tbl = wh.table(
        "raw_salesforce", "opportunity_contact_role",
        ["Id", "OpportunityId", "ContactId", "Role", "IsPrimary"],
    )

    # --- lead arrival timeline ------------------------------------------------
    account_ids = list(accounts)
    total_days = (end - start).days
    src_names = list(config.LEAD_SOURCES)
    src_share = [config.LEAD_SOURCES[s]["share"] for s in src_names]

    lead_dates = []
    for _ in range(config.N_LEADS):
        # Linear ramp: pipeline generation grows through the two years.
        u = float(rng.random())
        skew = u ** 0.82
        lead_dates.append(start + dt.timedelta(days=int(skew * total_days)))
    lead_dates.sort()

    # --- state advanced through the timeline ---------------------------------
    live_count: dict[str, int] = {}          # jurisdiction -> live customers
    go_live: list[tuple[dt.date, str]] = []  # heap of pending go-live events
    won_accounts: set[str] = set()

    opps: list[dict] = []
    wins: list[dict] = []
    lead_records: list[dict] = []
    hist_n = 0
    role_n = 0

    # --- the installed base the window opens with ----------------------------
    # These agencies were won before the marketing platform's retention window,
    # so their opportunities exist in the CRM with no lead to attribute them to —
    # which is exactly what a two-year export looks like. They also give the
    # foothold model something to be true about on day one.
    legacy_ids = [str(a) for a in rng.permutation(account_ids)[:config.N_LEGACY_CUSTOMERS]]
    for k, aid in enumerate(legacy_ids):
        acct = accounts[aid]
        ctype = acct["_contract_type"]
        spec = config.CONTRACT_TYPES[ctype]
        live_from = random_date(add_months(start, -config.LEGACY_LOOKBACK_MONTHS),
                                start - dt.timedelta(days=1))
        rep = _pick_rep(users, acct["_region"], ctype)
        amount = _acv(ctype, acct["Tier__c"])
        modules = _modules(ctype)
        oid = f"OPP-{80000 + k:05d}"
        created = live_from - dt.timedelta(days=lognormal_days(spec["cycle"]))
        opps.append({
            "Id": oid, "AccountId": aid, "OwnerId": rep["Id"],
            "Name": f"{acct['Name']} — Core Platform {created.year}",
            "StageName": "Closed Won", "Amount": amount,
            "Product_Modules__c": ";".join(modules), "Type": "New Business",
            "LeadSource": choice(src_names, src_share),
            "Procurement_Type__c": _procurement_type(ctype),
            "CreatedDate": created, "CloseDate": live_from,
            "IsWon": True, "IsClosed": True, "Fiscal_Year__c": None,
        })
        for stage_from, stage_to in zip(config.STAGES, config.STAGES[1:]):
            hist_n += 1
            frac = config.STAGES.index(stage_to) / (len(config.STAGES) - 1)
            hist_tbl.add(Id=f"OFH-{hist_n:06d}", OpportunityId=oid, Field="StageName",
                         OldValue=stage_from, NewValue=stage_to,
                         CreatedDate=ts(created + (live_from - created) * frac))
        won_accounts.add(aid)
        live_count[acct["_jurisdiction"]] = live_count.get(acct["_jurisdiction"], 0) + 1
        wins.append({
            "opp_id": oid, "account_id": aid, "close_date": live_from, "acv": amount,
            "modules": modules, "rep_id": rep["Id"], "source": "Existing Customer",
            "contract_type": ctype, "has_foothold": False,
        })

    for i, created in enumerate(lead_dates):
        # Apply every go-live that has happened by now, then measure the foothold.
        while go_live and go_live[0][0] <= created:
            _, jid = heapq.heappop(go_live)
            live_count[jid] = live_count.get(jid, 0) + 1

        # Prefer agencies that are not customers yet for new-business leads.
        acct = None
        for _ in range(6):
            cand = accounts[choice(account_ids)]
            if cand["Id"] not in won_accounts:
                acct = cand
                break
        acct = acct or accounts[choice(account_ids)]

        ctype = acct["_contract_type"]
        spec = config.CONTRACT_TYPES[ctype]
        jid = acct["_jurisdiction"]
        neighbor_live = sum(live_count.get(n, 0) for n in neighbors.get(jid, []))
        has_foothold = neighbor_live > 0

        source = choice(src_names, src_share)
        quality = config.LEAD_SOURCES[source]["quality"]

        lead_id = f"LD-{i + 1:05d}"
        rec = {
            "lead_id": lead_id,
            "account_id": acct["Id"],
            "source": source,
            "contract_type": ctype,
            "jurisdiction_id": jid,
            "created_at": created,
            "mql_at": None,
            "sql_at": None,
            "converted_opportunity_id": None,
            "status": "Open",
            "_has_foothold": has_foothold,
        }

        # Lead -> MQL -> SQL -> Opportunity. Source quality drives the top of the
        # funnel (and therefore cost per qualified lead / CAC by source).
        if not chance(min(0.95, config.LEAD_TO_MQL * quality)):
            rec["status"] = "Unqualified"
            lead_records.append(rec)
            continue
        rec["mql_at"] = created + dt.timedelta(days=uniform_int(2, 35))
        rec["status"] = "MQL"

        if not chance(min(0.95, config.MQL_TO_SQL * (0.85 + 0.15 * quality))):
            lead_records.append(rec)
            continue
        rec["sql_at"] = rec["mql_at"] + dt.timedelta(days=uniform_int(3, 30))
        rec["status"] = "SQL"

        if not chance(config.SQL_TO_OPP):
            lead_records.append(rec)
            continue

        # --- an opportunity is born ------------------------------------------
        opp_id = f"OPP-{len(opps) + 1001:05d}"
        rec["converted_opportunity_id"] = opp_id
        rec["status"] = "Converted"
        opp_created = rec["sql_at"] + dt.timedelta(days=uniform_int(0, 14))

        rep = _pick_rep(users, acct["_region"], ctype)
        amount = _acv(ctype, acct["Tier__c"])
        modules = _modules(ctype)

        # Stakeholders: bigger, later-stage deals pull in more of the buying
        # committee, and a champion + economic buyer genuinely helps you win.
        contact_pool = contacts_by_account.get(acct["Id"], [])
        roles: list[tuple[str, str]] = []
        if contact_pool:
            n_roles = min(len(contact_pool), uniform_int(1, 4))
            picked = list(rng.permutation(contact_pool))[:n_roles]
            # Which seats at the table got filled is itself uncertain — plenty of
            # gov deals run on an end user and a technical evaluator with no
            # economic buyer engaged, and those are the ones that stall.
            available = list(config.CONTACT_ROLES)
            for cid in picked:
                roles.append((str(cid), choice(available, [0.30, 0.22, 0.26, 0.22])))
        has_champion = any(r == "Champion" for _, r in roles)
        has_eb = any(r == "Economic Buyer" for _, r in roles)

        # Centred so the buying committee redistributes win probability rather
        # than inflating it — the segment base rates stay the base rates.
        stakeholder_mult = (1.18 if has_champion else 0.87) * (1.22 if has_eb else 0.90)
        source_win_mult = 1.0 + (quality - 1.0) * 0.35
        foothold_mult = spec["foothold_mult"] if has_foothold else 1.0
        target = float(np.clip(spec["win"] * foothold_mult * source_win_mult * stakeholder_mult, 0.01, 0.75))
        rates = _stage_rates(target)

        cycle = lognormal_days(spec["cycle"])
        cursor = opp_created
        stage = config.STAGES[0]
        transitions: list[tuple[str, str, dt.date]] = []
        outcome = "open"

        for s in config.STAGES[:-1]:
            dwell = max(1, int(cycle * config.STAGE_DWELL_SHARE[s] * float(rng.uniform(0.6, 1.5))))
            nxt = cursor + dt.timedelta(days=dwell)
            if nxt > end:
                outcome = "open"
                break
            if chance(rates[s]):
                new_stage = config.STAGES[config.STAGES.index(s) + 1]
                transitions.append((s, new_stage, nxt))
                cursor, stage = nxt, new_stage
                if new_stage == "Closed Won":
                    outcome = "won"
                    break
            else:
                transitions.append((s, config.CLOSED_LOST, nxt))
                cursor, stage = nxt, config.CLOSED_LOST
                outcome = "lost"
                break

        is_won = outcome == "won"
        is_closed = outcome in ("won", "lost")
        close_date = cursor if is_closed else None

        opp = {
            "Id": opp_id,
            "AccountId": acct["Id"],
            "OwnerId": rep["Id"],
            "Name": f"{acct['Name']} — {'Core Platform' if 'CORE' in modules else 'Platform'} {opp_created.year}",
            "StageName": stage,
            "Amount": amount,
            "Product_Modules__c": ";".join(modules),
            "Type": "New Business",
            "LeadSource": source,
            "Procurement_Type__c": _procurement_type(ctype),
            "CreatedDate": opp_created,
            "CloseDate": close_date,
            "IsWon": is_won,
            "IsClosed": is_closed,
            "Fiscal_Year__c": None,
        }
        opps.append(opp)

        for old, new, when in transitions:
            hist_n += 1
            hist_tbl.add(Id=f"OFH-{hist_n:06d}", OpportunityId=opp_id, Field="StageName",
                         OldValue=old, NewValue=new, CreatedDate=ts(when))

        for cid, role in roles:
            role_n += 1
            role_tbl.add(Id=f"OCR-{role_n:05d}", OpportunityId=opp_id, ContactId=cid,
                         Role=role, IsPrimary=(role == "Champion"))

        if is_won:
            won_accounts.add(acct["Id"])
            heapq.heappush(go_live, (close_date, jid))
            wins.append({
                "opp_id": opp_id,
                "account_id": acct["Id"],
                "close_date": close_date,
                "acv": amount,
                "modules": modules,
                "rep_id": rep["Id"],
                "source": source,
                "contract_type": ctype,
                "has_foothold": has_foothold,
            })

        lead_records.append(rec)

    # --- emit leads -----------------------------------------------------------
    for rec in lead_records:
        acct = accounts[rec["account_id"]]
        first, last = _person_from_lead(rec["lead_id"])
        domain = "".join(ch for ch in acct["Name"].lower() if ch.isalnum())[:14]
        tld = ".mil" if rec["contract_type"] == "Military" else ".gov"
        leads_tbl.add(
            lead_id=rec["lead_id"],
            email=f"{first[0].lower()}{last.lower()}@{domain}{tld}",
            first_name=first,
            last_name=last,
            source=rec["source"],
            contract_type=rec["contract_type"],
            account_id=rec["account_id"],
            jurisdiction_id=rec["jurisdiction_id"],
            created_at=ts(rec["created_at"]),
            mql_at=ts(rec["mql_at"]) if rec["mql_at"] else None,
            sql_at=ts(rec["sql_at"]) if rec["sql_at"] else None,
            converted_opportunity_id=rec["converted_opportunity_id"],
            status=rec["status"],
        )

    return {
        "opportunities": opps,
        "wins": wins,
        "leads": lead_records,
        "opp_table": opp_tbl,
        "hist_table": hist_tbl,
        "role_table": role_tbl,
        "hist_counter": hist_n,
        "role_counter": role_n,
        "won_accounts": won_accounts,
    }


_FIRST = ["Alex", "Dana", "Jordan", "Casey", "Riley", "Morgan", "Taylor", "Avery", "Quinn", "Reese",
          "Harper", "Rowan", "Skyler", "Emerson", "Parker", "Sawyer", "Blake", "Drew", "Elliot", "Finley"]
_LAST = ["Whitfield", "Delaney", "Marsh", "Okafor", "Nakamura", "Vasquez", "Bergström", "Halloran",
         "Ibarra", "Kensington", "Petrov", "Rowley", "Sandoval", "Thackeray", "Underwood", "Villareal",
         "Winslow", "Yarborough", "Zhao", "Abernathy"]


def _person_from_lead(lead_id: str) -> tuple[str, str]:
    n = int(lead_id.split("-")[1])
    return _FIRST[n % len(_FIRST)], _LAST[(n // len(_FIRST)) % len(_LAST)]


def emit_opportunities(wh: Warehouse, opps: list[dict]) -> None:
    """Written last so expansion and renewal deals land in the same table."""
    from .util import fiscal_year

    tbl = wh.get("raw_salesforce.opportunity")
    for o in opps:
        ref = o["CloseDate"] or o["CreatedDate"]
        tbl.add(
            Id=o["Id"],
            AccountId=o["AccountId"],
            OwnerId=o["OwnerId"],
            Name=o["Name"],
            StageName=o["StageName"],
            Amount=o["Amount"],
            Product_Modules__c=o["Product_Modules__c"],
            Type=o["Type"],
            LeadSource=o["LeadSource"],
            Procurement_Type__c=o["Procurement_Type__c"],
            CreatedDate=ts(o["CreatedDate"]),
            CloseDate=o["CloseDate"].isoformat() if o["CloseDate"] else None,
            IsWon=o["IsWon"],
            IsClosed=o["IsClosed"],
            Fiscal_Year__c=fiscal_year(ref),
        )
