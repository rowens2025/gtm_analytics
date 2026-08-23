"""Daily orchestration for the GTM analytics warehouse.

Airflow does not transform anything here. It decides *when* and *in what order*
the transformation runs, and what happens when a step fails — the same role
pipeline scheduling plays in a tool like Azure Synapse or ADF. dbt owns the SQL;
Airflow owns the schedule, the dependencies, the retries and the alerting.

Task order, and why it is this order:

    land_raw
        │  new source rows arrive first, or there is nothing to model
        ▼
    dbt_source_freshness  ──(warn only)
        │  a stale source is worth knowing about but is not worth failing the
        │  run over — yesterday's data modelled correctly still beats no refresh
        ▼
    dbt_snapshot
        │  BEFORE dbt run, not after. Snapshots capture the source as it is now;
        │  running them after the models would record state that the models have
        │  already consumed, and a same-day change would be lost.
        ▼
    dbt_run
        ▼
    dbt_test
        │  gates everything downstream — if the ARR bridge does not reconcile,
        │  nobody should be looking at a dashboard built on it
        ▼
    dbt_docs_generate   ┐
    cube_refresh        ┘  parallel; neither depends on the other
        ▼
    publish_ready

Run locally without a scheduler:  python dags/gtm_analytics_dag.py
"""
from __future__ import annotations

import os
import pendulum

from airflow.models.dag import DAG
from airflow.operators.bash import BashOperator
from airflow.operators.empty import EmptyOperator


REPO_ROOT = os.environ.get("GTM_REPO_ROOT", "/opt/gtm_analytics")
DBT_DIR = os.path.join(REPO_ROOT, "dbt", "gtm_warehouse")
DBT = f"cd {DBT_DIR} && DBT_PROFILES_DIR={DBT_DIR} dbt"

default_args = {
    "owner": "ryan.owens",
    "depends_on_past": False,
    "retries": 2,
    "retry_delay": pendulum.duration(minutes=5),
    "retry_exponential_backoff": True,
    "max_retry_delay": pendulum.duration(minutes=30),
    "email_on_failure": False,
}

with DAG(
    dag_id="gtm_analytics_daily",
    description="Land raw GTM data, rebuild the warehouse, test it, refresh the semantic layer.",
    default_args=default_args,
    # 05:15 UTC — after the overnight source exports land, before the working day
    # in any US timezone.
    schedule="15 5 * * *",
    start_date=pendulum.datetime(2024, 8, 1, tz="UTC"),
    catchup=False,
    max_active_runs=1,
    dagrun_timeout=pendulum.duration(hours=2),
    tags=["gtm", "dbt", "cube", "analytics"],
) as dag:

    # -----------------------------------------------------------------------
    # 1. Land raw.
    #
    # In this project the raw layer comes from the seeded generator, so a daily
    # run is a no-op against a fixed seed — regenerating would rewrite two years
    # of history every night and every "yesterday" number would move. In a real
    # deployment this task is where Fivetran/Airbyte sync status is checked, or
    # where an extract job runs.
    land_raw = BashOperator(
        task_id="land_raw",
        bash_command=(
            f"cd {REPO_ROOT} && "
            "echo 'raw layer is generator-seeded; skipping regeneration' && "
            "python -c \"from data_generator.load import connection_string; "
            "import psycopg; "
            "conn = psycopg.connect(connection_string()); "
            "print('raw_salesforce.opportunity rows:', "
            "conn.execute('select count(*) from raw_salesforce.opportunity').fetchone()[0])\""
        ),
    )

    # -----------------------------------------------------------------------
    # 2. Freshness. Warn, do not fail.
    dbt_source_freshness = BashOperator(
        task_id="dbt_source_freshness",
        bash_command=f"{DBT} source freshness || true",
        doc_md=(
            "Checks `_loaded_at` on every source against the thresholds in "
            "`_sources.yml`. Deliberately non-blocking: a stale source is a "
            "signal, not a reason to skip the run."
        ),
    )

    # -----------------------------------------------------------------------
    # 3. Snapshots, before the models.
    dbt_snapshot = BashOperator(
        task_id="dbt_snapshot",
        bash_command=f"{DBT} snapshot",
        doc_md=(
            "Captures current-state source rows into Type-2 history going "
            "forward. Runs BEFORE `dbt run` — snapshots read the source as it is "
            "now, and running them afterwards would miss a same-day change that "
            "the models had already consumed.\n\n"
            "Note this is not where the two years of history come from: that is "
            "reconstructed from the CDC change logs in `int_account_scd`. "
            "Snapshots only capture change from their first run onward."
        ),
    )

    # -----------------------------------------------------------------------
    # 4. Build.
    dbt_run = BashOperator(
        task_id="dbt_run",
        bash_command=f"{DBT} run",
        doc_md="Staging (views) -> intermediate -> marts. `fct_pipeline_snapshot` is incremental.",
    )

    # -----------------------------------------------------------------------
    # 5. Test — the gate.
    dbt_test = BashOperator(
        task_id="dbt_test",
        bash_command=f"{DBT} test",
        retries=0,  # a failing test is a real failure; retrying just repeats it
        doc_md=(
            "Uniqueness and not-null on every key, relationships on foreign keys, "
            "accepted_values on the categoricals, plus three singular tests:\n\n"
            "- `assert_arr_movement_reconciles` — the ARR waterfall buckets must "
            "sum exactly to the month-over-month snapshot delta\n"
            "- `assert_nrr_excludes_new_logos` — GRR cannot exceed 100%, and NRR "
            "must equal its decomposed components\n"
            "- `assert_stage_history_is_coherent` — no negative dwell, one current "
            "stage per deal, closed deals reach a terminal stage\n\n"
            "Everything downstream is gated on this. A dashboard built on an ARR "
            "bridge that does not tie out is worse than no dashboard."
        ),
    )

    # -----------------------------------------------------------------------
    # 6. Publish, in parallel.
    dbt_docs_generate = BashOperator(
        task_id="dbt_docs_generate",
        bash_command=f"{DBT} docs generate",
        doc_md="Builds the lineage DAG and column-level catalogue served at /dbt-docs.",
    )

    cube_refresh = BashOperator(
        task_id="cube_refresh_preaggregations",
        bash_command=(
            "curl -sS -X POST "
            '-H "Content-Type: application/json" '
            '-H "Authorization: $CUBEJS_API_SECRET" '
            '-d \'{"query":{"measures":["arr_snapshot.arr"]}}\' '
            "$CUBE_API_URL/cubejs-api/v1/load "
            "|| echo 'cube unreachable; pre-aggregations will rebuild on next query'"
        ),
        doc_md=(
            "Warms Cube's pre-aggregations so the first dashboard visitor after a "
            "refresh does not pay for the rollup. Non-blocking — a cold Cube "
            "serves correct numbers, just more slowly."
        ),
    )

    publish_ready = EmptyOperator(
        task_id="publish_ready",
        doc_md="Marker: the warehouse is rebuilt, tested and the semantic layer is warm.",
    )

    (
        land_raw
        >> dbt_source_freshness
        >> dbt_snapshot
        >> dbt_run
        >> dbt_test
        >> [dbt_docs_generate, cube_refresh]
        >> publish_ready
    )


if __name__ == "__main__":
    dag.test()
