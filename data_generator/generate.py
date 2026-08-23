"""Entry point.

    python -m data_generator.generate            # generate + print a summary
    python -m data_generator.generate --load     # ...and land it in Neon
    python -m data_generator.generate --ddl      # rewrite warehouse/01_schemas.sql

Same seed, same warehouse — every number in the dashboard is reproducible.
"""
from __future__ import annotations

import argparse
import os
import sys
import time

from . import billing, config, crm, geo, marketing, messiness, ops, product, simulate
from .load import full_ddl, load
from .util import Warehouse


def build() -> tuple[Warehouse, dict]:
    wh = Warehouse()

    g = geo.build(wh)
    users = crm.build_users(wh)
    accounts = crm.build_accounts(g)
    contacts = crm.build_contacts(wh, accounts)
    campaigns = marketing.build_campaigns(wh)

    sim = simulate.run(wh, accounts, users, g, contacts)
    bill = billing.build(wh, accounts, users, sim["wins"], sim)

    # Opportunities are written after billing so expansion and renewal deals land
    # in the same table as new business.
    simulate.emit_opportunities(wh, sim["opportunities"])
    crm.emit_accounts(wh, accounts, sim["won_accounts"])
    crm.emit_account_change_log(wh, accounts)

    marketing.build_members(wh, campaigns, sim["leads"])
    marketing.build_ad_spend(wh)
    product.build(wh, accounts, bill["live_windows"])
    ops.build_quotas(wh, users)
    ops.build_sales_expense(wh, sim["wins"])

    dirt = messiness.apply(wh)
    ctx = {"accounts": accounts, "sim": sim, "billing": bill, "messiness": dirt}
    return wh, ctx


def verify(ctx: dict) -> None:
    """Check that the signals declared in config.py are actually *in* the data.

    This is the generator-side mirror of the dbt tests: if the uplift or the
    segment spread isn't visible here, the marts have nothing to discover.
    """
    opps = {o["Id"]: o for o in ctx["sim"]["opportunities"]}
    foothold_by_opp = {
        lead["converted_opportunity_id"]: lead["_has_foothold"]
        for lead in ctx["sim"]["leads"] if lead["converted_opportunity_id"]
    }
    accounts = ctx["accounts"]

    # Restrict to a *matured* cohort. Losses exit the funnel early while wins
    # need the full cycle, so any window that includes recently-created deals
    # under-counts wins. The mart that measures these rates has to do the same.
    import datetime as _dt
    end = config.end_date()

    cells: dict[tuple[str, bool], list[int]] = {}
    for oid, fh in foothold_by_opp.items():
        o = opps.get(oid)
        if not o:
            continue
        ctype = accounts[o["AccountId"]]["_contract_type"]
        matured_by = end - _dt.timedelta(days=int(config.CONTRACT_TYPES[ctype]["cycle"] * 1.6))
        if o["CreatedDate"] > matured_by:
            continue
        if not o["IsClosed"]:
            continue
        cells.setdefault((ctype, fh), []).append(1 if o["IsWon"] else 0)

    print("\nSIGNAL CHECK — new-business win rate by contract type x foothold (matured cohort)")
    print(f"  {'contract type':<18} {'no foothold':>22} {'foothold':>22} {'uplift':>8}")
    for ctype in config.CONTRACT_TYPES:
        no = cells.get((ctype, False), [])
        yes = cells.get((ctype, True), [])
        r_no = sum(no) / len(no) if no else 0.0
        r_yes = sum(yes) / len(yes) if yes else 0.0
        uplift = (r_yes / r_no) if r_no else float("nan")
        target = config.CONTRACT_TYPES[ctype]["foothold_mult"]
        print(f"  {ctype:<18} {r_no:>8.1%} (n={len(no):>5}) {r_yes:>8.1%} (n={len(yes):>5})"
              f" {uplift:>6.2f}x  target {target:.2f}x  base {config.CONTRACT_TYPES[ctype]['win']:.0%}")

    footholded = sum(1 for v in foothold_by_opp.values() if v)
    print(f"  leads with a foothold: {footholded / max(len(foothold_by_opp), 1):.1%}"
          f"  (target ~{config.TARGET_FOOTHOLD_SHARE:.0%})")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Generate the GTM raw layer.")
    ap.add_argument("--load", action="store_true", help="load into Neon (GTM_DATABASE_URL)")
    ap.add_argument("--ddl", action="store_true", help="rewrite warehouse/01_schemas.sql")
    args = ap.parse_args(argv)

    t0 = time.time()
    print(f"seed={config.SEED}  window={config.start_date()} -> {config.end_date()}"
          f"  ({config.MONTHS_OF_HISTORY} months)")
    wh, ctx = build()

    print("\nRAW TABLES")
    print(wh.summary())

    all_opps = ctx["sim"]["opportunities"]
    new_biz = [o for o in all_opps if o["Type"] == "New Business"]
    nb_closed = [o for o in new_biz if o["IsClosed"]]
    nb_won = [o for o in nb_closed if o["IsWon"]]
    print(f"\n  opportunities: {len(all_opps):,}   new business: {len(new_biz):,}"
          f"   expansion/renewal: {len(all_opps) - len(new_biz):,}"
          f"   open pipeline: {sum(1 for o in all_opps if not o['IsClosed']):,}")
    print(f"  new-business win rate (closed): {len(nb_won) / max(len(nb_closed), 1):.1%}")

    verify(ctx)

    print("\nMESSINESS INJECTED")
    for k, v in sorted(ctx["messiness"].items()):
        print(f"  {k:<50} {v:>7,}")

    if args.ddl:
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        path = os.path.join(root, "warehouse", "01_schemas.sql")
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(full_ddl(wh))
        print(f"\nwrote {path}")

    if args.load:
        print("\nLOADING INTO NEON")
        load(wh)

    print(f"\ndone in {time.time() - t0:.1f}s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
