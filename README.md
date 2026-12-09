# Canadian mortgage rates, dbt, and three engines that mostly agree

I built this because I wanted one small pipeline I could run anywhere and actually trust. It pulls mortgage and policy rates from the Bank of Canada's Valet API (free, no key, no drama), lands them, and builds a dbt star schema. The same dbt project runs on DuckDB on my laptop, on Snowflake, and the gold layer also exists in Databricks. Airflow runs the whole thing end to end.

It's a portfolio project. The data is real public data, the pipeline is mine, and nothing here touches my employer's systems.

## Does it work?

Yes, and I checked more than once because the first Snowflake run failed (more on that below).

- Silver load: 161 rows. Prime 53, 5-year mortgage 53, policy rate 55. Nov 2025 to Nov 2026.
- `dbt build` on Snowflake: PASS=35 (6 models, 28 tests, 1 snapshot). DuckDB regression also 35. That was Nov 24.
- Databricks gold layer: rebuilt and validated Nov 20, reconciliation checks all zero.
- Airflow: 5 tasks, all green. Ingest, dbt run, snapshot, test, verify.
- Snowflake clone / Time Travel / COPY INTO: scripted in `snowflake/session4_native_features.sql`. I still owe myself that run, it's on my list.

Latest numbers in the repo (Nov 18): 5-year mortgage 6.19%, prime 4.70%, policy rate 2.50%. These are posted rates, not what anyone actually negotiates at a bank counter. The series are national, so `dim_geography` has exactly one row. Canada. I know, a one-row dimension looks silly. Inventing regional splits would look better and be fake, so one row it is.

## The spread thing, because this is where I got stubborn

Mortgage rates are weekly. The policy rate is daily. So on any given mortgage observation date, there may or may not be a policy rate that day.

My rule: spread only exists when both rates exist on the same day. Otherwise NULL.

The easy alternative is forward-fill, carry last week's policy rate forward and pretend. Everyone does it. I don't like it. A forward-filled spread is a number I made up and then forgot I made up. NULL is annoying in a chart and honest in a table, and I'd rather explain a gap than defend a fiction. So the fact table has NULL spreads and I'm fine with that.

## Stuff that broke, kept in the code on purpose

Snowflake's `GENERATOR` wants a literal constant for `ROWCOUNT`. I fed it `datediff(...) + 1` like a reasonable person and got compilation error 001015. The fix is a 10,000-row block filtered down to max_date. It's in `models/marts/dim_date.sql` with a comment, because future me will absolutely try the reasonable thing again.

Also: my first Snowflake login timed out at 120 seconds with `threads: 4` on a cold trial warehouse. Single-threaded login worked instantly. Trial warehouses wake up slowly, apparently so do I.

`dim_date.sql` and `fact_mortgage_rates.sql` branch on `target.type` for date functions. I went back and forth on this. One codebase with two small branches, or two clean copies that drift apart in a month? Branches won. The business logic lives in one place.

The snapshot (`snap_rate_types`) uses a check strategy on series labels. Labels live outside this pipeline, so if the Bank renames a series, I want a new version, not rewritten history. `dim_rate_type` is built from the snapshot (one row per series version) and the fact resolves its key point-in-time, so a rename changes future rows only. So far the snapshot has produced zero new versions. Nothing changed. Correct, if anticlimactic.

## Run it yourself

Local, free, no account:

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python3 python/ingest.py --recent 52
cp profiles.yml.example profiles.yml
dbt deps --profiles-dir . --project-dir .
dbt build --profiles-dir . --project-dir .   # expect PASS=35
```

On Snowflake there's a longer walkthrough in `snowflake/SNOWFLAKE_IMPLEMENTATION_GUIDE.md` (I wrote it in Chinese, that's the language I debug in). Short version: run `snowflake/full_implementation.sql` top to bottom in Snowsight, load `data/silver/mortgage_rates.csv`, then dbt with key-pair auth. No passwords in the repo, the example profile has placeholders only.

Series I use, if you want to poke the API yourself:

- `V80691335` conventional mortgage, 5-year, weekly
- `V80691311` prime rate, weekly
- `V39079` policy rate, business daily

## Where things are

```
python/ingest.py          Valet API -> bronze JSON -> silver CSV, incremental with a watermark
models/staging/           stg_rates, stg_rate_types
models/marts/             dim_date, dim_rate_type, dim_geography, fact_mortgage_rates
models/schema.yml         the 28 tests
snapshots/                SCD Type 2 on series labels
snowflake/                full script, guide, session logs
databricks/               gold layer port
orchestration/dags/       the Airflow DAG
data_quality/checks.sql   6 data-quality checks (each returns a failing-row count; 0 = pass; last run 2026-12-08: all pass). They use dbt ref() — swap in a table name to run them standalone
```

## Related projects

Two sibling portfolio projects live in their own repos: [psp-analytics](https://github.com/Viena20/psp-analytics) (patient support program metrics on synthetic data) and [saas-customer-analytics](https://github.com/Viena20/saas-customer-analytics) (subscription metrics: MRR bridge, churn, NRR/GRR, LTV:CAC).

## What I'm not claiming

dbt, Airflow, Databricks and Snowflake in this repo are portfolio experience. Runnable, tested, mine. Not production deployments at an employer, no SLAs, no on-call stories. My production work is Fabric and Power BI at PCL, different repo, different life.

No forecasting either. The fact table stores observed rates and spreads. If I could forecast mortgage rates I would not be writing READMEs.

Yuchen Zhang, Richmond BC. Data Analyst at PCL Construction by day, building toward analytics engineering roles in financial data.
