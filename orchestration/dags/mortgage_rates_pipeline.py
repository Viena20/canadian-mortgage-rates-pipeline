"""mortgage_rates_pipeline — Airflow orchestration for the dbt portfolio project.

Task graph (each step is a separate task so failures are isolated and
any single step can be retried without re-running the whole pipeline):

    ingest_rates >> dbt_run >> dbt_snapshot >> dbt_test >> verify_counts

- ingest_rates : python/ingest.py pulls the latest Bank of Canada Valet
                 observations (incremental by watermark — safe to re-run).
- dbt_run      : builds the 6 dbt models (staging views + marts tables).
- dbt_snapshot : SCD Type 2 history capture for the rate-type dimension.
- dbt_test     : the 28 dbt data tests. If this task fails, the run
                 fails — bad data never reaches "verified".
- verify_counts: prints the resulting fact row count and snapshot row
                 count as the run's closing evidence.

Local demo (no scheduler needed):
    export AIRFLOW_HOME=<project>/orchestration/airflow_home
    airflow db migrate
    airflow dags test mortgage_rates_pipeline 2026-11-20

In production this same DAG runs on a schedule (@daily below); the
scheduler would trigger it and alert on task failure.
"""

from __future__ import annotations

from datetime import datetime, timedelta
from pathlib import Path

from airflow import DAG
from airflow.operators.bash import BashOperator

# This file lives in <project>/orchestration/dags/, so the project root
# is two levels up. All commands run from the project root because the
# ingest script and dbt profile use project-relative paths.
PROJECT_ROOT = Path(__file__).resolve().parents[2]
PY = PROJECT_ROOT / ".venv" / "bin" / "python"
DBT = PROJECT_ROOT / ".venv" / "bin" / "dbt"
DBT_FLAGS = "--profiles-dir . --project-dir ."

default_args = {
    "owner": "yuchen",
    "retries": 1,
    "retry_delay": timedelta(minutes=1),
}

with DAG(
    dag_id="mortgage_rates_pipeline",
    description="Ingest BoC rates, build dbt models, snapshot SCD2, test, verify.",
    start_date=datetime(2026, 11, 20),
    schedule="@daily",
    catchup=False,
    default_args=default_args,
    tags=["portfolio", "dbt", "mortgage-rates"],
) as dag:

    ingest_rates = BashOperator(
        task_id="ingest_rates",
        bash_command=f"cd {PROJECT_ROOT} && {PY} python/ingest.py --recent 52",
    )

    dbt_run = BashOperator(
        task_id="dbt_run",
        bash_command=f"cd {PROJECT_ROOT} && {DBT} run {DBT_FLAGS}",
    )

    dbt_snapshot = BashOperator(
        task_id="dbt_snapshot",
        bash_command=f"cd {PROJECT_ROOT} && {DBT} snapshot {DBT_FLAGS}",
    )

    dbt_test = BashOperator(
        task_id="dbt_test",
        bash_command=f"cd {PROJECT_ROOT} && {DBT} test {DBT_FLAGS}",
    )

    verify_counts = BashOperator(
        task_id="verify_counts",
        bash_command=(
            f"cd {PROJECT_ROOT} && {PY} -c \""
            "import duckdb; "
            "con = duckdb.connect('target/mortgage_rates.duckdb', read_only=True); "
            "print('fact_mortgage_rates rows:', "
            "con.execute('select count(*) from main.fact_mortgage_rates').fetchone()[0]); "
            "print('snap_rate_types rows:', "
            "con.execute('select count(*) from snapshots.snap_rate_types').fetchone()[0])"
            "\""
        ),
    )

    ingest_rates >> dbt_run >> dbt_snapshot >> dbt_test >> verify_counts
