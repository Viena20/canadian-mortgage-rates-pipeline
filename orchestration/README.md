# Airflow orchestration — mortgage_rates_pipeline

## What this is
An Apache Airflow 2.10.5 DAG (`dags/mortgage_rates_pipeline.py`) that
orchestrates the whole portfolio pipeline as five separate tasks:

```
ingest_rates >> dbt_run >> dbt_snapshot >> dbt_test >> verify_counts
```

Each step is its own task on purpose: failures are isolated to one step,
a failed step can be retried without re-running everything upstream,
and the test task acts as a gate — if `dbt test` fails, the run fails
and the data is never "verified".

- **ingest_rates** — `python/ingest.py --recent 52` (Bank of Canada
  Valet API, incremental by watermark, safe to re-run)
- **dbt_run** — builds the 6 models
- **dbt_snapshot** — SCD Type 2 capture for the rate-type dimension
- **dbt_test** — the 28 data tests
- **verify_counts** — prints fact + snapshot row counts as closing evidence

Schedule is `@daily` with `catchup=False`; `retries=1` per task.

## Run it locally (no scheduler needed)
```bash
cd <project root>
export AIRFLOW_HOME=$PWD/orchestration/airflow_home
export AIRFLOW__CORE__DAGS_FOLDER=$PWD/orchestration/dags
export AIRFLOW__CORE__LOAD_EXAMPLES=False
orchestration/.venv/bin/airflow db migrate        # first time only
orchestration/.venv/bin/airflow dags test mortgage_rates_pipeline 2026-11-20
```
Full log of the verified run: `orchestration/airflow_demo_run.log`.

## Verified result (2026-11-20)
All 5 tasks SUCCESS, exit code 0:
- ingest pulled fresh observations — fact table grew 158 → **161 rows**
  (proof the incremental watermark works end-to-end)
- dbt_run PASS=6, dbt_snapshot PASS=1, dbt_test PASS=28
- verify_counts: `fact_mortgage_rates rows: 161`, `snap_rate_types rows: 3`

## How to say it in an interview
"I orchestrated the pipeline with Airflow — ingest, dbt run, snapshot,
and dbt test as separate tasks in a daily DAG. Tests are a hard gate:
if a data test fails, the DAG fails before anything is treated as
verified. Each task retries independently, so a transient API failure
doesn't restart the whole pipeline."
