# Interview prep — the three quick-builds (Asana Senior Analytics Engineer)

Honest framing for all three: these are **portfolio-project builds**,
done locally, that demonstrate the concepts on a real working pipeline.
Never describe them as PCL production work. The production equivalents
at PCL are the Fabric Lakehouse, the semantic models, and Power
Automate — draw that parallel when asked "have you done this at work?"

## 1. dbt snapshots / SCD Type 2 — DONE, verified 2026-11-20
- Added `snap_rate_types` snapshot (check strategy on series_label,
  rate_category, frequency) to the rate-type dimension.
- Demonstrated with a simulated source rename in an isolated copy:
  old version closed (`dbt_valid_to` set), new version opened; the
  other series untouched. Full pipeline `dbt build` PASS=35.
- Details + reproduction steps: `snapshots/README.md`.
- **Say it:** "I added SCD Type 2 history tracking with a dbt snapshot
  and a check strategy, so dimension changes close the old version
  instead of overwriting history."

## 2. Airflow orchestration — DONE, verified 2026-11-20
- Airflow 2.10.5 DAG `mortgage_rates_pipeline`: ingest >> dbt run >>
  dbt snapshot >> dbt test >> verify_counts, @daily, retries=1.
- Verified run: all 5 tasks SUCCESS; ingest pulled new observations
  (fact rows 158 → 161); dbt test PASS=28 as a hard gate.
- Details + full run log: `orchestration/README.md`,
  `orchestration/airflow_demo_run.log`.
- **Say it:** "I orchestrated the pipeline in Airflow with tests as a
  hard gate between build and verified data."

## 3. Databricks gold layer — DONE, verified 2026-11-20
- Ran in her own Databricks **Free Edition** workspace (Unity Catalog,
  catalog `workspace`, schema `mortgage_rates`), serverless compute.
- Silver CSV uploaded to a UC Volume, read with PySpark into a Delta
  table (161 rows); gold layer rebuilt in Spark SQL: dim_rate_type (3),
  dim_date (366 rows, a full year via sequence/explode), dim_geography,
  fact_mortgage_rates (161) — all Delta tables.
- Validation query: nulls / orphan FKs / duplicate keys / out-of-range
  all **0**; reconciliation silver = fact = 161; DESCRIBE DETAIL
  confirms format = delta.
- One real bug happened and was fixed live: the dim_date SQL was
  missing its FROM clause; Databricks' error + Genie diagnosis found
  it, one-line fix, full re-run 10/10 cells succeeded. Good story for
  "tell me about a time you debugged something."
- Notebook: `databricks/gold_layer_notebook.py` (local copy matches
  the version that ran).
- **Say it:** "I ported the gold layer to Databricks — Delta tables
  in Unity Catalog, built with PySpark and Spark SQL — to validate
  the same dimensional model on Spark."

## Likely follow-ups to be ready for
- "dbt or hand-written SQL at PCL?" — Production transformation at PCL
  is Fabric + Power BI semantic models; dbt is this portfolio project.
  The concepts (staging → marts, tests, snapshots) transfer directly.
- "Airflow or Power Automate?" — Power Automate at PCL; Airflow here.
  Same orchestration ideas: dependencies, retries, failure alerts.
- "Databricks experience?" — Portfolio only: the Free Edition gold
  layer port above (Delta + Unity Catalog + Spark SQL). Never claim
  production Databricks.
- Row counts: the fact table grows with each ingest (161 rows as of
  2026-11-20). Say "160+ rows and growing incrementally", or check the
  current count before quoting a number.
