"""Create the read-only role and the two application-owned tables.

Runs `warehouse/02_readonly_role.sql` with a generated password substituted in,
then prints the read-only connection string to put in
`GTM_DATABASE_URL_READONLY`.

The role matters more than it might look. Every agent-facing path — the MCP
server, the chat agent, the dashboard — connects through it, and a connection
that physically cannot write to the marts is worth more than application code
promising it won't. Validation is the first line; the grant is the one that holds
when a tool definition is wrong.

    python scripts/setup_app_schema.py
    python scripts/setup_app_schema.py --password "your-own-password"
"""
from __future__ import annotations

import argparse
import os
import secrets
import sys
from urllib.parse import quote, urlparse, urlunparse

import psycopg

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from data_generator.load import connection_string  # noqa: E402


def readonly_url(owner_url: str, password: str) -> str:
    u = urlparse(owner_url)
    netloc = f"gtm_readonly:{quote(password, safe='')}@{u.hostname}"
    if u.port:
        netloc += f":{u.port}"
    return urlunparse((u.scheme, netloc, u.path, u.params, u.query, u.fragment))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--password", help="Password for gtm_readonly (generated if omitted).")
    args = ap.parse_args()

    password = args.password or secrets.token_urlsafe(24)

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    sql_path = os.path.join(root, "warehouse", "02_readonly_role.sql")
    sql = open(sql_path, encoding="utf-8").read()

    if "change-me-before-running" not in sql:
        raise SystemExit("expected the placeholder password in 02_readonly_role.sql")
    sql = sql.replace("change-me-before-running", password.replace("'", "''"))

    owner = connection_string()
    with psycopg.connect(owner, autocommit=True) as conn:
        conn.execute(sql)
        # Re-set the password unconditionally, so re-running the script with a
        # new password actually rotates it rather than silently keeping the old
        # one (the CREATE ROLE above is guarded by an existence check).
        conn.execute(f"alter role gtm_readonly with password '{password}'")

    print("created/updated:")
    print("  role   gtm_readonly  (select on gtm_marts; insert/update on two gtm_app tables)")
    print("  schema gtm_app")
    print("  table  gtm_app.custom_metric_expressions")
    print("  table  gtm_app.forecast_scenarios")
    print()
    print("Add this to .env / Vercel as GTM_DATABASE_URL_READONLY:")
    print()
    print(f"  {readonly_url(owner, password)}")
    print()

    # Prove the grants actually behave, rather than assuming the DDL did what it
    # says. A read-only role that can still write is worse than no role at all,
    # because everyone stops checking.
    print("verifying the grants...")
    with psycopg.connect(readonly_url(owner, password), autocommit=True) as ro:
        n = ro.execute("select count(*) from gtm_marts.dim_metrics").fetchone()[0]
        print(f"  can read gtm_marts.dim_metrics          {n} rows")

        for schema, table, should_fail in (
            ("gtm_marts", "dim_metrics", True),
            ("raw_salesforce", "opportunity", True),
        ):
            try:
                ro.execute(f"delete from {schema}.{table} where false")
                print(f"  PROBLEM: write to {schema}.{table} was permitted")
            except Exception:
                print(f"  cannot write to {schema}.{table:<22} (as intended)")

        try:
            ro.execute("select count(*) from raw_salesforce.opportunity")
            print("  PROBLEM: raw schema is readable")
        except Exception:
            print("  cannot read raw_salesforce             (as intended)")

        ro.execute(
            "insert into gtm_app.forecast_scenarios (scenario_id, name, params) "
            "values ('probe', 'grant probe', '{}'::jsonb) "
            "on conflict (scenario_id) do update set name = excluded.name"
        )
        print("  can write gtm_app.forecast_scenarios    (as intended)")

        # Delete is deliberately not granted — the app may create and amend
        # scenarios and custom metrics, but it may not destroy them. Cleaning up
        # the probe therefore has to happen as the owner.
        try:
            ro.execute("delete from gtm_app.forecast_scenarios where scenario_id = 'probe'")
            print("  PROBLEM: delete on gtm_app.forecast_scenarios was permitted")
        except Exception:
            print("  cannot delete from gtm_app tables       (as intended)")

    with psycopg.connect(owner, autocommit=True) as conn:
        conn.execute("delete from gtm_app.forecast_scenarios where scenario_id = 'probe'")


if __name__ == "__main__":
    main()
