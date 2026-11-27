-- Snowflake hands-on — star schema rebuild (2026-11-22)
-- Trial account (Standard, AWS US West Oregon)
-- Warehouse: LEARNING_WH (X-Small, AUTO_SUSPEND=60)
-- Source: MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER (161 rows, loaded from data/silver/mortgage_rates.csv)

CREATE WAREHOUSE IF NOT EXISTS learning_wh
  WITH WAREHOUSE_SIZE = 'X-SMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE;

CREATE DATABASE IF NOT EXISTS mortgage_db;
CREATE SCHEMA IF NOT EXISTS mortgage_db.silver;

CREATE TABLE IF NOT EXISTS mortgage_db.silver.mortgage_rates_silver (
  observation_date DATE,
  series_code      STRING,
  series_label     STRING,
  rate_pct         FLOAT,
  source           STRING
);
-- Loaded via Snowsight Load Data UI (CSV, header skipped): 161 rows inserted.

CREATE SCHEMA IF NOT EXISTS mortgage_db.gold;

CREATE OR REPLACE TABLE mortgage_db.gold.dim_rate_type AS
SELECT DISTINCT series_code, series_label
FROM mortgage_db.silver.mortgage_rates_silver;

CREATE OR REPLACE TABLE mortgage_db.gold.dim_date AS
SELECT DISTINCT
  observation_date,
  YEAR(observation_date)    AS year,
  MONTH(observation_date)   AS month,
  MONTHNAME(observation_date) AS month_name,
  DAY(observation_date)     AS day_of_month,
  DAYOFWEEK(observation_date) AS day_of_week,
  QUARTER(observation_date) AS quarter
FROM mortgage_db.silver.mortgage_rates_silver;

CREATE OR REPLACE TABLE mortgage_db.gold.dim_geography AS
SELECT 'CA' AS country_code, 'Canada' AS country_name, 'National' AS level;

-- Grain: 1 row per (observation_date, series_code).
-- Spreads are same-day only; NULL when no same-day reference rate (no forward-fill) — same rule as the dbt models.
CREATE OR REPLACE TABLE mortgage_db.gold.fact_mortgage_rates AS
SELECT
  s.observation_date,
  s.series_code,
  s.rate_pct,
  s.rate_pct - p.rate_pct  AS spread_vs_policy,
  s.rate_pct - pr.rate_pct AS spread_vs_prime
FROM mortgage_db.silver.mortgage_rates_silver s
LEFT JOIN mortgage_db.silver.mortgage_rates_silver p
  ON p.observation_date = s.observation_date AND p.series_code = 'V39079'
LEFT JOIN mortgage_db.silver.mortgage_rates_silver pr
  ON pr.observation_date = s.observation_date AND pr.series_code = 'V80691311';
