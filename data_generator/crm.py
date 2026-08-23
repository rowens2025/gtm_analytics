"""Salesforce-shaped CRM objects: users, accounts, contacts, and the account
change log.

Accounts are built as plain dicts first because their current-state fields
(`Type`, tier) only settle once the funnel simulation has decided who actually
became a customer — raw CRM is a snapshot of *now*, with the past living in the
change logs.
"""
from __future__ import annotations

import datetime as dt

from . import config
from .util import Warehouse, add_months, chance, choice, fake, iso, random_date, ts, uniform_int


NAME_PATTERNS = {
    "Municipal": ["City of {j}", "{j} Municipal Services", "{j} Public Works", "{j} Permitting Office"],
    "Military": ["Fort {w} Command", "{w} Support Command", "Joint Base {w}", "{w} Logistics Command"],
    "Land Management": ["{j} Land Office", "{j} Resource Management", "{j} Parks & Lands", "{j} Forestry Division"],
    "State Agency": ["{s} Department of Administration", "{s} Office of Licensing", "{s} Agency of Records",
                     "{s} Bureau of Permits"],
    "Utility": ["{j} Water District", "{j} Utility Authority", "{j} Power & Light", "{j} Sanitation District"],
}

TIERS = ["Tier 1", "Tier 2", "Tier 3"]


def build_users(wh: Warehouse) -> list[dict]:
    tbl = wh.table("raw_salesforce", "user", ["Id", "Name", "Team", "Region", "IsActive", "CreatedDate"])
    users: list[dict] = []
    start = config.start_date()
    for i in range(config.N_REPS):
        region = config.REGIONS[i % len(config.REGIONS)]
        team = (
            "Federal & Defense" if i % 7 == 0
            else "Enterprise Public Sector" if i % 3 == 0
            else "Regional Government"
        )
        u = {
            "Id": f"USR-{i + 1:02d}",
            "Name": fake.name(),
            "Team": team,
            "Region": region,
            "IsActive": not (i % 17 == 0),  # a couple of departed reps
            "CreatedDate": ts(random_date(add_months(start, -18), start)),
        }
        users.append(u)
        tbl.add(**u)
    return users


def build_accounts(geo: dict) -> dict[str, dict]:
    """Accounts as dicts (rows are emitted later, once the simulation has run)."""
    jurisdictions = list(geo["jurisdictions"].values())
    types = list(config.CONTRACT_TYPES)
    weights = [config.CONTRACT_TYPES[t]["weight"] for t in types]

    start, end = config.start_date(), config.end_date()
    accounts: dict[str, dict] = {}

    # Agencies are scattered across the map, not packed into the first N
    # jurisdictions — so a neighbour is often somewhere we have no presence.
    from .util import rng
    placement = list(rng.permutation(len(jurisdictions))[:config.N_ACCOUNTS])

    for i in range(config.N_ACCOUNTS):
        jur = jurisdictions[int(placement[i])]
        ctype = choice(types, weights)
        spec = config.CONTRACT_TYPES[ctype]
        short = jur["name"].rsplit(" ", 1)[0]
        name = choice(NAME_PATTERNS[ctype]).format(j=short, s=jur["state_code"], w=fake.last_name())

        aid = f"ACC-{i + 1:04d}"
        accounts[aid] = {
            "Id": aid,
            "Name": name,
            "Type": "Prospect",  # settled after the simulation
            "BillingState": jur["state_code"],
            "Region__c": jur["region"],
            "Segment__c": spec["segment"],
            "Contract_Type__c": ctype,
            "Jurisdiction_Id__c": jur["jurisdiction_id"],
            "Funding_Source__c": choice(config.FUNDING_SOURCES, [0.68, 0.32]),
            "Tier__c": choice(TIERS, [0.25, 0.45, 0.30]),
            "Parent_Region_Id": f"REG-{config.REGIONS.index(jur['region']) + 1:02d}",
            "CreatedDate": random_date(add_months(start, -8), end),
            # internal, not emitted
            "_contract_type": ctype,
            "_jurisdiction": jur["jurisdiction_id"],
            "_region": jur["region"],
        }
    return accounts


def emit_accounts(wh: Warehouse, accounts: dict[str, dict], customer_ids: set[str]) -> None:
    tbl = wh.table(
        "raw_salesforce", "account",
        ["Id", "Name", "Type", "BillingState", "Region__c", "Segment__c", "Contract_Type__c",
         "Jurisdiction_Id__c", "Funding_Source__c", "Tier__c", "Parent_Region_Id", "CreatedDate"],
    )
    for aid, a in accounts.items():
        tbl.add(
            Id=a["Id"],
            Name=a["Name"],
            Type="Customer" if aid in customer_ids else "Prospect",
            BillingState=a["BillingState"],
            Region__c=a["Region__c"],
            Segment__c=a["Segment__c"],
            Contract_Type__c=a["Contract_Type__c"],
            Jurisdiction_Id__c=a["Jurisdiction_Id__c"],
            Funding_Source__c=a["Funding_Source__c"],
            Tier__c=a["Tier__c"],
            Parent_Region_Id=a["Parent_Region_Id"],
            CreatedDate=ts(a["CreatedDate"]),
        )


def emit_account_change_log(wh: Warehouse, accounts: dict[str, dict]) -> None:
    """Effective-dated attribute changes — the CDC feed dbt turns into SCD-2.

    Only the *changes* are recorded, exactly as a change-data-capture stream
    would deliver them; no valid_from/valid_to is pre-baked.
    """
    tbl = wh.table(
        "raw_salesforce", "account_change_log",
        ["change_id", "account_id", "field_name", "old_value", "new_value", "effective_date"],
    )
    start, end = config.start_date(), config.end_date()
    n = 0
    for aid, a in accounts.items():
        # ~18% of accounts see an attribute move over two years.
        if not chance(0.18):
            continue
        for field, values in (
            ("Tier__c", TIERS),
            ("Funding_Source__c", config.FUNDING_SOURCES),
            ("Segment__c", ["Local", "County", "State", "Federal"]),
        ):
            if not chance(0.45):
                continue
            old = a[field]
            new = choice([v for v in values if v != old])
            n += 1
            tbl.add(
                change_id=f"ACL-{n:05d}",
                account_id=aid,
                field_name=field,
                old_value=old,
                new_value=new,
                effective_date=random_date(add_months(start, 2), add_months(end, -1)),
            )


def build_contacts(wh: Warehouse, accounts: dict[str, dict]) -> dict[str, list[str]]:
    tbl = wh.table(
        "raw_salesforce", "contact",
        ["Id", "AccountId", "Name", "Title", "Email", "Phone", "CreatedDate"],
    )
    titles = [
        "Director of Operations", "IT Manager", "Chief Information Officer", "Program Manager",
        "Procurement Officer", "Deputy Director", "Systems Administrator", "Budget Analyst",
        "Permitting Supervisor", "Records Manager",
    ]
    by_account: dict[str, list[str]] = {}
    n = 0
    for aid, a in accounts.items():
        contacts = []
        for _ in range(uniform_int(2, 5)):
            n += 1
            cid = f"CON-{n:05d}"
            first, last = fake.first_name(), fake.last_name()
            domain = "".join(ch for ch in a["Name"].lower() if ch.isalnum())[:14]
            tld = ".mil" if a["_contract_type"] == "Military" else ".gov"
            contacts.append(cid)
            tbl.add(
                Id=cid,
                AccountId=aid,
                Name=f"{first} {last}",
                Title=choice(titles),
                Email=f"{first[0].lower()}{last.lower()}@{domain}{tld}",
                Phone=fake.numerify("###-###-####"),
                CreatedDate=ts(a["CreatedDate"]),
            )
        by_account[aid] = contacts
    return by_account
