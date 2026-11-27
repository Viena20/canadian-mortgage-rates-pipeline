-- Session 4 — Snowflake-native features: COPY INTO, Time Travel, zero-copy clone
-- ============================================================================
-- WHO / WHAT: your own trial account, warehouse LEARNING_WH
--   (X-Small, auto-suspend 60s), database MORTGAGE_DB.
--   Source data is the same 161-row mortgage-rates set from sessions 1-2:
--   SILVER.MORTGAGE_RATES_SILVER (161 rows; V80691311 prime = 53,
--   V80691335 5-yr mortgage = 53, V39079 overnight target = 55).
--   Gold star schema already built in GOLD (see star_schema.sql).
--
-- WHY NOW: Week 1 of the one-month AI-direction Analytics Engineer goal
--   (deadline 2026-12-23) lists exactly these three features after the dbt
--   port, which is DONE (2026-11-24, dbt build PASS=35 on Snowflake).
--   This session needs no dbt and no approval — it runs entirely in
--   Snowsight, in a SANDBOX schema. Trial expires ~Dec 22.
--
-- HOW: run the blocks top to bottom in Snowsight, one at a time, and check
--   each EXPECTED result before moving on. Everything happens in a SANDBOX
--   schema; SILVER and GOLD are never written to. ~25 minutes.
--
-- COLD-START NOTE: the first query after idle can take 1-2 minutes while
--   LEARNING_WH resumes — that is the same cold start that timed out the
--   first dbt build. Do NOT cancel it; let it finish.
--
-- WHAT TO SEND BACK TO MUSE when done: the three COUNT(*) results (clone
--   = 161, COPY test = 161, per-series 53/53/55) and the Time Travel
--   before/after rate for the row you updated. That is the evidence that
--   lets Muse log this session as verified.
-- ============================================================================

USE WAREHOUSE LEARNING_WH;
USE DATABASE MORTGAGE_DB;

-- ----------------------------------------------------------------------------
-- A. ZERO-COPY CLONE (5 min) — an instant, storage-sharing copy for testing
-- ----------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS MORTGAGE_DB.SANDBOX;

CREATE OR REPLACE TABLE MORTGAGE_DB.SANDBOX.FACT_CLONE
  CLONE MORTGAGE_DB.GOLD.FACT_MORTGAGE_RATES;

-- EXPECTED: 161
SELECT COUNT(*) AS clone_rows FROM MORTGAGE_DB.SANDBOX.FACT_CLONE;

-- Interview line: "A clone is created instantly and shares the underlying
-- storage until either copy changes — so I can spin up a throwaway copy of
-- a gold table for testing without copying 161 rows (or a billion rows) and
-- without touching production data."

-- ----------------------------------------------------------------------------
-- B. TIME TRAVEL (10 min) — see (and recover) data as it was before a change
--    Do this ONLY on the SANDBOX clone, never on GOLD.
-- ----------------------------------------------------------------------------
-- 1. Pick a row and note its current value.
SELECT OBSERVATION_DATE, SERIES_CODE, RATE_PCT
FROM MORTGAGE_DB.SANDBOX.FACT_CLONE
WHERE SERIES_CODE = 'V80691311'
ORDER BY OBSERVATION_DATE DESC
LIMIT 1;

-- 2. Write down the timestamp this returns — it is your "before" marker.
SELECT CURRENT_TIMESTAMP() AS before_update_ts;

-- 3. Break the row on purpose (clone only — GOLD is untouched).
UPDATE MORTGAGE_DB.SANDBOX.FACT_CLONE
SET RATE_PCT = 99.99
WHERE SERIES_CODE = 'V80691311'
  AND OBSERVATION_DATE = (
    SELECT MAX(OBSERVATION_DATE) FROM MORTGAGE_DB.SANDBOX.FACT_CLONE
    WHERE SERIES_CODE = 'V80691311'
  );

-- 4. Confirm it is broken now...
SELECT OBSERVATION_DATE, SERIES_CODE, RATE_PCT
FROM MORTGAGE_DB.SANDBOX.FACT_CLONE
WHERE SERIES_CODE = 'V80691311'
ORDER BY OBSERVATION_DATE DESC
LIMIT 1;
-- EXPECTED: RATE_PCT = 99.99

-- 5. ...and look back at it as it was, using the timestamp from step 2.
--    Paste that timestamp in place of 'YYYY-MM-DD HH:MM:SS' below.
SELECT OBSERVATION_DATE, SERIES_CODE, RATE_PCT
FROM MORTGAGE_DB.SANDBOX.FACT_CLONE
  AT (TIMESTAMP => 'YYYY-MM-DD HH:MM:SS'::TIMESTAMP_LTZ)
WHERE SERIES_CODE = 'V80691311'
ORDER BY OBSERVATION_DATE DESC
LIMIT 1;
-- EXPECTED: the original rate from step 1 (not 99.99).

-- Interview line: "I updated a value in a clone, then used Time Travel —
-- AT(TIMESTAMP => ...) — to query the table as it was before the update and
-- confirm the original value. On a trial account the retention window is a
-- day, which is plenty for recovering from a bad load or a bad UPDATE."

-- ----------------------------------------------------------------------------
-- C. COPY INTO bulk load (10 min) — the programmatic way to load a file,
--    instead of the Load Data UI used in session 1.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE TABLE MORTGAGE_DB.SANDBOX.MORTGAGE_RATES_COPY_TEST (
  observation_date DATE,
  series_code      STRING,
  series_label     STRING,
  rate_pct         FLOAT,
  source           STRING
);

CREATE STAGE IF NOT EXISTS MORTGAGE_DB.SANDBOX.RATES_STAGE;

-- In Snowsight: open Databases > MORTGAGE_DB > SANDBOX > Stages >
-- RATES_STAGE, and upload this local file (the same one as session 1):
--   data/silver/mortgage_rates.csv
-- Then run:

COPY INTO MORTGAGE_DB.SANDBOX.MORTGAGE_RATES_COPY_TEST
FROM @MORTGAGE_DB.SANDBOX.RATES_STAGE/mortgage_rates.csv
FILE_FORMAT = (TYPE = 'CSV' SKIP_HEADER = 1 FIELD_OPTIONALLY_ENCLOSED_BY = '"')
ON_ERROR = 'ABORT_STATEMENT';

-- EXPECTED: 161 rows loaded; then these two checks should match session 1.
SELECT COUNT(*) AS copy_rows FROM MORTGAGE_DB.SANDBOX.MORTGAGE_RATES_COPY_TEST;

SELECT series_code, COUNT(*) AS n
FROM MORTGAGE_DB.SANDBOX.MORTGAGE_RATES_COPY_TEST
GROUP BY series_code ORDER BY series_code;
-- EXPECTED: V39079 = 55, V80691311 = 53, V80691335 = 53.

-- Interview line: "For bulk loads I use COPY INTO from a stage with an
-- explicit CSV file format — header skipped, error handling set — instead
-- of clicking through the UI, so the load is repeatable and scriptable.
-- I verified it by matching the row counts and per-series counts against
-- the UI load from session 1."

-- ----------------------------------------------------------------------------
-- CLEANUP — removes the clone, the stage and the test table.
-- SILVER and GOLD are untouched.
-- ----------------------------------------------------------------------------
DROP SCHEMA IF EXISTS MORTGAGE_DB.SANDBOX CASCADE;
