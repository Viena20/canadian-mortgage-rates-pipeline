# Snowflake port, session notes

Same mortgage-rates project, third engine (after DuckDB/dbt and Databricks).
My own Snowflake free trial (Standard, AWS US West Oregon, 30 days / $400 credits, no card). Warehouse LEARNING_WH, X-Small, auto-suspend 60s because credits are not free even when they are free.

## Session 1 — load (done 2026-11-22 ~20:26 local)
- Created LEARNING_WH, MORTGAGE_DB, SILVER schema, MORTGAGE_RATES_SILVER table (5 cols).
- Loaded data/silver/mortgage_rates.csv via Snowsight Load Data UI — **161 rows inserted**.
- Verified: COUNT(*) = 161; per series V80691311 (prime) = 53, V80691335 (5-yr mortgage) = 53, V39079 (overnight target) = 55.

## Session 2 — star schema in pure Snowflake SQL (done 2026-11-22 ~20:34 local)
SQL: `star_schema.sql` in this folder. GOLD schema:
- dim_rate_type = 3 rows · dim_date = 97 rows (= distinct dates in silver, cross-checked) · dim_geography = 1 row · fact_mortgage_rates = 161 rows.
- Validations (same checks as my dbt tests, written as plain SQL): duplicates on (date, series) = 0; orphan fact series codes = 0; null keys = 0.
- Spread rule carried over exactly: same-day only, NULL when no same-day reference (e.g. 2026-11-19 has no prime rate → spread_vs_prime is NULL; no forward-fill).

## Session 3 — dbt on Snowflake (DONE 2026-11-24 ~21:33 local)
- dbt-snowflake 1.12.5 installed in the project venv; Snowflake target added to profiles.yml (account <yours>, user <yours>, warehouse LEARNING_WH, database MORTGAGE_DB, schema DBT, threads 1).
- Auth: RSA key pair, NOT password — private key `~/.snowflake/rsa_key.p8` (this machine only), public key registered on my Snowflake user (RSA_PUBLIC_KEY_FP set, checked). I never typed my Snowflake password into any script.
- First run (2026-11-23) failed before any model ran: login timed out after 120s (threads 4). Retry reconfigured to single-threaded (threads 1) — login worked immediately on 2026-11-24.
- First single-threaded run: PASS=29, ERROR=1, SKIP=5 — `dim_date` failed: Snowflake's GENERATOR needs a literal constant ROWCOUNT, not a computed `datediff(...) + 1` (SQL compilation error 001015). Fixed in `models/marts/dim_date.sql`: fixed 10,000-row GENERATOR block filtered to max_date (see the comment in the file — a real debugging story for interviews).
- **Second run (2026-11-24 ~21:34 local): `Completed successfully — Done. PASS=35 WARN=0 ERROR=0 SKIP=0`** in 20.3s. Models in MORTGAGE_DB.DBT: dim_date 366 rows (calendar spine min→max, cf. session 2's 97 distinct-date version), dim_geography 1, dim_rate_type 3, fact_mortgage_rates 161, snapshot snap_rate_types (0 new rows — nothing changed), 28 tests PASS.
- DuckDB regression re-run the same night: 35/35 (28 pass + 7 success) — the Snowflake dialect branches did not break the DuckDB build.
- She can now honestly say: "ran my dbt project on Snowflake" (portfolio experience). Week 1 of the one-month goal is now: Snowflake dbt port DONE; remaining week-1 items are the Snowflake-native features (COPY INTO, Time Travel, zero-copy clone).
