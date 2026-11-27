# Canadian Mortgage Rates Pipeline — dbt · Snowflake · Databricks · Airflow

An end-to-end data-engineering project built from **real public Canadian
data** (Bank of Canada Valet API). Python ingestion → Bronze / Silver /
Gold medallion layers → a dbt star schema with 28 automated tests → the
same models running on **DuckDB, Snowflake, and Databricks**, orchestrated
by **Airflow**. Built as interview-ready evidence of pipeline thinking —
not production data, not employer data.

**Status:** portfolio project, actively built Nov 2026. Not affiliated with
the Bank of Canada, CMLS, or Nesto. No employer data is used anywhere.

## Verified results

| Check | Result | When |
|---|---|---|
| Silver load | **161 rows** (2025-11-19 → 2026-11-19; prime 53, 5-yr mortgage 53, policy 55) | 2026-11-22 |
| Snowflake SQL star schema | dim_rate_type 3, dim_date 97, dim_geography 1, fact 161; all validations 0 | 2026-11-22 |
| `dbt build` on **Snowflake** | **PASS=35** (6 models, 28 tests, 1 snapshot), 20.3s | 2026-11-24 |
| `dbt build` on **DuckDB** (regression) | **PASS=35** | 2026-11-24 |
| Databricks gold layer | 10/10 notebook cells, Delta tables, validations 0 | 2026-11-20 |
| Airflow DAG (5 tasks) | all succeeded; ingest → dbt run → snapshot → test → verify | 2026-11-20 |
| Snowflake native features (clone / Time Travel / COPY INTO) | scripted in `snowflake/session4_native_features.sql`, run pending | — |

## Architecture

```mermaid
flowchart LR
    API[Bank of Canada<br/>Valet API] --> ING[python/ingest.py<br/>incremental, watermark]
    ING --> BRZ[Bronze<br/>raw JSON]
    BRZ --> SLV[Silver<br/>mortgage_rates.csv<br/>161 rows]
    SLV --> STG[dbt staging<br/>stg_rates, stg_rate_types]
    STG --> MART[dbt marts — star schema<br/>dim_date, dim_rate_type,<br/>dim_geography, fact_mortgage_rates]
    MART --> SF[Snowflake<br/>MORTGAGE_DB.DBT]
    MART --> DB[Databricks<br/>Delta gold, Unity Catalog]
    MART --> DD[DuckDB<br/>local]
    ING -.-> AF[Airflow<br/>mortgage_rates_pipeline]
    AF -.-> STG
```

## Data — real, free, no key

**Bank of Canada Valet API** — official, free, no registration.
Docs: https://www.bankofcanada.ca/valet-api-how-to/

| Series | Label | Frequency |
|---|---|---|
| `V80691335` | Conventional mortgage, 5-year | Weekly |
| `V80691311` | Prime rate | Weekly |
| `V39079` | Target for the overnight rate (policy rate) | Business daily |

Latest observations in this repo (2026-11-18): 5-year mortgage **6.19%**,
prime **4.70%**, policy rate **2.50%**. Posted rates are list rates, not
contract rates. The series are **national** — there is deliberately no
lender-level or regional breakdown, so `dim_geography` has exactly one row
(Canada, national). No lender, borrower, or regional data is invented.

## Reproduce it on Snowflake

Full step-by-step guide (Chinese):
[`snowflake/SNOWFLAKE_IMPLEMENTATION_GUIDE.md`](snowflake/SNOWFLAKE_IMPLEMENTATION_GUIDE.md).
Short version:

```sql
-- 1. In Snowsight, run snowflake/full_implementation.sql top to bottom:
--    warehouse + database + Silver load (161 rows) + Gold star schema
--    (3 / 97 / 1 / 161) + validation queries (all expect 0).
--    Load the CSV from data/silver/mortgage_rates.csv (UI or COPY INTO).
```

```bash
# 2. dbt on Snowflake (key-pair auth, no password — see the guide §4):
cp snowflake/profiles_snowflake.example.yml profiles.yml  # fill in your values
pip install dbt-core==1.12.7 dbt-snowflake==1.12.5
dbt build --target snowflake --profiles-dir . --project-dir .
# Expected: Done. PASS=35 WARN=0 ERROR=0 SKIP=0
```

Or run it locally for free, forever (DuckDB — no account needed):

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python3 python/ingest.py --recent 52        # Bronze JSON + Silver CSV/Parquet
cp profiles.yml.example profiles.yml
dbt deps --profiles-dir . --project-dir .
dbt build --profiles-dir . --project-dir .   # Expected: PASS=35
```

## Design decisions (the interesting parts)

- **Spreads are same-day only.** A weekly mortgage observation with no
  policy observation that day gets a `NULL` spread — no silent
  forward-fill. A `NULL` spread is honest; an invented one is not.
- **One model, three engines.** `dim_date.sql` and
  `fact_mortgage_rates.sql` branch on `target.type` (Snowflake vs DuckDB
  date functions); the business logic is written once. Switching engines
  is a profile change, not a rewrite.
- **Real debugging, kept in the code.** Snowflake's `GENERATOR` requires
  a literal constant `ROWCOUNT` — a computed `datediff(...) + 1` fails
  with SQL compilation error 001015. Fixed with a 10,000-row block
  filtered to `max_date` (see the comment in `models/marts/dim_date.sql`).
  The first Snowflake login also timed out at 120s with `threads: 4` on a
  cold trial warehouse; single-threaded login worked immediately.
- **SCD Type 2 where it matters.** Series labels/categories live outside
  this pipeline, so `snap_rate_types` snapshots them with a `check`
  strategy — a label change opens a new version instead of rewriting
  history. (0 new rows so far: nothing has changed yet, which is the
  correct result.)
- **Tests are the contract.** 28 dbt tests (`unique`, `not_null`,
  `accepted_values`, `relationships`, range check) plus the same checks as
  plain SQL in `snowflake/full_implementation.sql`. A failing test is a
  data problem — investigate the load, don't delete the test.

## Layout

```
README.md                        — this file
python/ingest.py                 — Valet API → Bronze JSON → Silver CSV/Parquet, incremental
models/
  staging/  _sources.yml, stg_rates.sql, stg_rate_types.sql
  marts/    dim_date.sql, dim_rate_type.sql, dim_geography.sql, fact_mortgage_rates.sql
  schema.yml                     — 28 dbt tests
snapshots/snap_rate_types.sql    — SCD Type 2 snapshot (check strategy)
snowflake/
  full_implementation.sql        — Sessions 1+2 in one script (setup → Silver → Gold → checks)
  SNOWFLAKE_IMPLEMENTATION_GUIDE.md — full step-by-step guide
  star_schema.sql                — Session 2 original SQL
  session4_native_features.sql   — Session 4: clone / Time Travel / COPY INTO
  profiles_snowflake.example.yml — dbt Snowflake profile template (placeholders only)
  README.md                      — per-session run log with dates and row counts
databricks/                      — Databricks gold-layer port (notebook + notes)
orchestration/dags/              — Airflow DAG: ingest → dbt run → snapshot → test → verify
data_quality/checks.sql          — 6 standalone DQ checks (0 failing rows = pass)
powerbi/POWER_BI_NOTES.md        — semantic model, relationships, DAX measures
data/silver/mortgage_rates.csv   — committed input data (161 rows, public source)
.github/workflows/dbt-ci.yml    — CI: ingest + dbt deps/run/test on push / PR
```

## What this project does not claim

- No production pipeline ownership, uptime, or SLAs. dbt / Airflow /
  Databricks / Snowflake here are **portfolio** experience — verified and
  runnable, but not production deployments at an employer.
- No fabricated lender, borrower, loan, or regional data.
- No forecasting: the fact table stores observed rates and spreads only.
- No credentials, keys, or personal data in this repo. `profiles.yml`
  (real values) is git-ignored; only `*.example.yml` templates are committed.

## Author

**Yuchen Zhang** — Data Analyst, Business Transformation at PCL
Construction (Microsoft Fabric Lakehouse, SQL, Python, Power BI, DAX).
Building toward Analytics Engineering roles in financial data.
