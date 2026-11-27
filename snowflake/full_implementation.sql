-- ============================================================================
-- Canadian Mortgage Rates — FULL Snowflake implementation (Sessions 1 + 2)
-- ============================================================================
-- WHAT THIS IS
--   One script that rebuilds the whole Snowflake side of the project on a
--   FRESH Snowflake account, top to bottom, in Snowsight:
--     Session 1 — warehouse + database + Silver load (161 rows)
--     Session 2 — Gold star schema in pure Snowflake SQL (3 / 97 / 1 / 161)
--     Validations — the same checks the dbt tests enforce, as plain SQL
--   The dbt-on-Snowflake port (Session 3) and the native-features session
--   (Session 4) are NOT in this file — they have their own steps in
--   SNOWFLAKE_IMPLEMENTATION_GUIDE.md. This file is the SQL half.
--
-- VERIFIED AGAINST (2026-11-22, on a trial account):
--   Silver 161 rows (V80691311 prime = 53, V80691335 5-yr mortgage = 53,
--   V39079 overnight target = 55); Gold dim_rate_type 3, dim_date 97,
--   dim_geography 1, fact_mortgage_rates 161; all validations 0.
--   The dbt port of the same models (Session 3, 2026-11-24) passed
--   `dbt build --target snowflake` PASS=35 (6 models, 28 tests, 1 snapshot).
--
-- HOW TO RUN IT
--   1. In Snowsight, open a new SQL Worksheet.
--   2. Run Part 0 (setup). Then follow the LOAD step in Part 1 — it needs
--      the CSV file data/silver/mortgage_rates.csv uploaded once (see the
--      comments there; two ways: Load Data UI, or COPY INTO from a stage).
--   3. Run the rest top to bottom. Every CHECK block states its EXPECTED
--      result — stop and investigate if a number differs.
--
-- COST: everything here runs on an X-Small warehouse with auto-suspend 60s.
--   The whole script costs a few Snowflake credits at most. A 30-day trial
--   ($400 credits) is far more than enough.
--
-- DATA: Bank of Canada Valet API (official, free, no key). The CSV is
--   committed in this repo at data/silver/mortgage_rates.csv (161 rows,
--   2025-11-19 → 2026-11-19). Posted rates are list rates, not contract
--   rates. No lender / borrower / regional data exists in this project.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- PART 0 — WAREHOUSE, DATABASE, SCHEMAS
-- ----------------------------------------------------------------------------
CREATE WAREHOUSE IF NOT EXISTS LEARNING_WH
  WITH WAREHOUSE_SIZE = 'X-SMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE;

USE WAREHOUSE LEARNING_WH;

CREATE DATABASE IF NOT EXISTS MORTGAGE_DB;
CREATE SCHEMA IF NOT EXISTS MORTGAGE_DB.SILVER;
CREATE SCHEMA IF NOT EXISTS MORTGAGE_DB.GOLD;

-- ----------------------------------------------------------------------------
-- PART 1 — SILVER LOAD (Session 1)
--   Target table: MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER (5 columns).
--   Source file: data/silver/mortgage_rates.csv (header row, 161 data rows).
--
--   WAY A — Load Data UI (what Session 1 actually used, 2026-11-22):
--     Snowsight > Data > Databases > MORTGAGE_DB > SILVER >
--     MORTGAGE_RATES_SILVER > ... > Load Data > upload the CSV >
--     File format: CSV, "First row is header" checked, then Load.
--     Result: 161 rows inserted.
--
--   WAY B — COPY INTO from a stage (scriptable, repeatable; this is also
--   what Session 4 practises). Run the block below instead of the UI:
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER (
  observation_date DATE,
  series_code      STRING,
  series_label     STRING,
  rate_pct         FLOAT,
  source           STRING
);

-- -- Uncomment for Way B (first upload the CSV to the stage in Snowsight:
-- -- Databases > MORTGAGE_DB > SILVER > Stages > RATES_STAGE > + Files):
-- CREATE STAGE IF NOT EXISTS MORTGAGE_DB.SILVER.RATES_STAGE;
-- COPY INTO MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER
-- FROM @MORTGAGE_DB.SILVER.RATES_STAGE/mortgage_rates.csv
-- FILE_FORMAT = (TYPE = 'CSV' SKIP_HEADER = 1 FIELD_OPTIONALLY_ENCLOSED_BY = '"')
-- ON_ERROR = 'ABORT_STATEMENT';

-- ----------------------------------------------------------------------------
-- CHECK 1 — Silver row counts (run after the load, either way)
--   EXPECTED: total 161; V80691311 = 53, V80691335 = 53, V39079 = 55.
-- ----------------------------------------------------------------------------
SELECT COUNT(*) AS silver_rows FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER;

SELECT series_code, COUNT(*) AS n
FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER
GROUP BY series_code ORDER BY series_code;

SELECT MIN(observation_date) AS min_date, MAX(observation_date) AS max_date,
       COUNT(DISTINCT observation_date) AS distinct_dates
FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER;
-- EXPECTED: min 2025-11-19, max 2026-11-19, distinct dates 97.

-- ----------------------------------------------------------------------------
-- PART 2 — COMPATIBILITY VIEW FOR dbt (Session 3 prerequisite)
--   dbt resolves source('silver', 'mortgage_rates') as
--   <target database>.SILVER.MORTGAGE_RATES, so the Silver table needs
--   this thin view under the name dbt expects. Same 5 columns, no logic.
--   (Created in Snowsight 2026-11-23; the Session 3 dbt run reads it.)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW MORTGAGE_DB.SILVER.MORTGAGE_RATES AS
SELECT
  observation_date,
  series_code,
  series_label,
  rate_pct,
  source
FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER;

SELECT COUNT(*) AS view_rows FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES;
-- EXPECTED: 161.

-- ----------------------------------------------------------------------------
-- PART 3 — GOLD STAR SCHEMA, PURE SNOWFLAKE SQL (Session 2)
--   Grain: 1 row per (observation_date, series_code).
--   Spread rule (same as the dbt fact model): spreads are computed against
--   the SAME-DAY reference rate only. When a date has no same-day policy
--   or prime observation, the spread is NULL — no silent forward-fill.
--   Example: 2026-11-19 has no prime rate, so spread_vs_prime is NULL.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE TABLE MORTGAGE_DB.GOLD.DIM_RATE_TYPE AS
SELECT DISTINCT series_code, series_label
FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER;

CREATE OR REPLACE TABLE MORTGAGE_DB.GOLD.DIM_DATE AS
SELECT DISTINCT
  observation_date,
  YEAR(observation_date)      AS year,
  MONTH(observation_date)     AS month,
  MONTHNAME(observation_date) AS month_name,
  DAY(observation_date)       AS day_of_month,
  DAYOFWEEK(observation_date) AS day_of_week,
  QUARTER(observation_date)   AS quarter
FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER;

CREATE OR REPLACE TABLE MORTGAGE_DB.GOLD.DIM_GEOGRAPHY AS
SELECT 'CA' AS country_code, 'Canada' AS country_name, 'National' AS level;

CREATE OR REPLACE TABLE MORTGAGE_DB.GOLD.FACT_MORTGAGE_RATES AS
SELECT
  s.observation_date,
  s.series_code,
  s.rate_pct,
  s.rate_pct - p.rate_pct  AS spread_vs_policy,
  s.rate_pct - pr.rate_pct AS spread_vs_prime
FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER s
LEFT JOIN MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER p
  ON p.observation_date = s.observation_date AND p.series_code = 'V39079'
LEFT JOIN MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER pr
  ON pr.observation_date = s.observation_date AND pr.series_code = 'V80691311';

-- ----------------------------------------------------------------------------
-- CHECK 2 — Gold row counts
--   EXPECTED: dim_rate_type 3, dim_date 97, dim_geography 1, fact 161.
-- ----------------------------------------------------------------------------
SELECT 'dim_rate_type'       AS table_name, COUNT(*) AS n FROM MORTGAGE_DB.GOLD.DIM_RATE_TYPE
UNION ALL SELECT 'dim_date', COUNT(*) FROM MORTGAGE_DB.GOLD.DIM_DATE
UNION ALL SELECT 'dim_geography', COUNT(*) FROM MORTGAGE_DB.GOLD.DIM_GEOGRAPHY
UNION ALL SELECT 'fact_mortgage_rates', COUNT(*) FROM MORTGAGE_DB.GOLD.FACT_MORTGAGE_RATES;

-- ----------------------------------------------------------------------------
-- CHECK 3 — Validations (the SQL equivalent of the dbt tests).
--   EXPECTED: every query returns 0. A non-zero result is a data problem —
--   investigate the Silver load, do not delete the check.
-- ----------------------------------------------------------------------------

-- 3a. No duplicate grain: (observation_date, series_code) must be unique.
SELECT COUNT(*) AS duplicate_grain_rows
FROM (
  SELECT observation_date, series_code, COUNT(*) AS c
  FROM MORTGAGE_DB.GOLD.FACT_MORTGAGE_RATES
  GROUP BY observation_date, series_code
  HAVING c > 1
);
-- EXPECTED: 0.

-- 3b. No orphan series codes: every fact series must exist in dim_rate_type.
SELECT COUNT(*) AS orphan_series_rows
FROM MORTGAGE_DB.GOLD.FACT_MORTGAGE_RATES f
WHERE f.series_code NOT IN (SELECT series_code FROM MORTGAGE_DB.GOLD.DIM_RATE_TYPE);
-- EXPECTED: 0.

-- 3c. No null keys: observation_date and series_code are never null.
SELECT COUNT(*) AS null_key_rows
FROM MORTGAGE_DB.GOLD.FACT_MORTGAGE_RATES
WHERE observation_date IS NULL OR series_code IS NULL OR rate_pct IS NULL;
-- EXPECTED: 0.

-- 3d. Rates in a plausible range (Bank of Canada rates outside 0–30% are
--      bad data, not a market move — same rule as ingest.py and schema.yml).
SELECT COUNT(*) AS out_of_range_rows
FROM MORTGAGE_DB.GOLD.FACT_MORTGAGE_RATES
WHERE rate_pct <= 0 OR rate_pct > 30;
-- EXPECTED: 0.

-- ----------------------------------------------------------------------------
-- CHECK 4 — Spot-check the spread rule (read the numbers, don't just count).
--   2026-11-18: mortgage 6.19, prime 4.70, policy 2.50 — all three exist,
--   so both spreads are populated: vs policy 3.69, vs prime 1.49.
--   2026-11-19: only the policy rate (2.50) was published — the mortgage
--   and prime rows do not exist that day, so no spread is invented.
-- ----------------------------------------------------------------------------
SELECT observation_date, series_code, rate_pct, spread_vs_policy, spread_vs_prime
FROM MORTGAGE_DB.GOLD.FACT_MORTGAGE_RATES
WHERE observation_date IN ('2026-11-18', '2026-11-19')
ORDER BY observation_date, series_code;

-- ----------------------------------------------------------------------------
-- DONE — Sessions 1 + 2 rebuilt.
-- Next: Session 3 (dbt on Snowflake) and Session 4 (COPY INTO, Time Travel,
-- zero-copy clone) — see SNOWFLAKE_IMPLEMENTATION_GUIDE.md.
-- When the trial ends, nothing here is lost: this file + the CSV +
-- the dbt models in /models reproduce everything on any new account
-- (or locally on DuckDB with `dbt build --target dev`).
-- ============================================================================
