-- PSP star schema + metrics. Runs on DuckDB; Snowflake needs date-function swaps only.
-- Definitions live in README.md. Short version: PDC denominator never shrinks,
-- persistency is a 60-day gap rule, and if a metric looks too good I probably broke it.

CREATE OR REPLACE VIEW stg_patients AS SELECT * FROM read_csv_auto('data/patients.csv');
CREATE OR REPLACE VIEW stg_enrollments AS SELECT * FROM read_csv('data/enrollments.csv', all_varchar=true);
CREATE OR REPLACE VIEW stg_fills AS SELECT * FROM read_csv_auto('data/fills.csv');
CREATE OR REPLACE VIEW stg_copay AS SELECT * FROM read_csv('data/copay_claims.csv', all_varchar=true);
CREATE OR REPLACE VIEW stg_touch AS SELECT * FROM read_csv_auto('data/touchpoints.csv');
CREATE OR REPLACE VIEW stg_ae AS SELECT * FROM read_csv_auto('data/adverse_events.csv');
CREATE OR REPLACE VIEW dim_program AS SELECT * FROM read_csv_auto('data/programs.csv');

CREATE OR REPLACE TABLE dim_patient AS
SELECT patient_id, program_id, province, payer_type, enrollment_channel,
       case_manager_id, pharmacy_id
FROM stg_patients;

CREATE OR REPLACE TABLE fact_enrollment AS
SELECT patient_id,
       CAST(enrollment_date AS DATE) AS enrollment_date,
       CAST(benefits_verification_date AS DATE) AS benefits_verification_date,
       CAST(NULLIF(copay_decision_date,'') AS DATE) AS copay_decision_date,
       copay_status,
       CAST(NULLIF(first_fill_date,'') AS DATE) AS first_fill_date,
       CAST(NULLIF(discontinuation_date,'') AS DATE) AS discontinuation_date,
       NULLIF(discontinuation_reason,'') AS discontinuation_reason,
       DATE_DIFF('day', CAST(enrollment_date AS DATE), CAST(NULLIF(first_fill_date,'') AS DATE)) AS days_to_first_fill
FROM stg_enrollments;

CREATE OR REPLACE TABLE fact_fill AS
SELECT patient_id, CAST(fill_date AS DATE) AS fill_date, days_supply, pharmacy_id,
       CAST(fill_date AS DATE) + CAST(days_supply AS INTEGER) AS supply_end_date
FROM stg_fills;

-- covered days = distinct calendar days with supply on hand. Overlapping
-- supply from an early refill is counted once and does not extend coverage
-- (stockpiling is not modelled); double-counting a day would inflate PDC.
CREATE OR REPLACE TABLE patient_coverage AS
WITH windows AS (
  SELECT e.patient_id, e.first_fill_date,
         COALESCE(e.discontinuation_date, DATE '2026-06-30') AS obs_end
  FROM fact_enrollment e WHERE e.first_fill_date IS NOT NULL
),
covered AS (
  SELECT DISTINCT w.patient_id, CAST(d AS DATE) AS covered_day
  FROM windows w
  JOIN fact_fill f ON f.patient_id = w.patient_id
  JOIN generate_series(f.fill_date, f.supply_end_date - 1, INTERVAL 1 DAY) AS g(d) ON TRUE
  WHERE CAST(d AS DATE) BETWEEN w.first_fill_date AND w.obs_end
)
SELECT w.patient_id,
       DATE_DIFF('day', w.first_fill_date, w.obs_end) + 1 AS observation_days,
       COUNT(c.covered_day) AS covered_days,
       ROUND(COUNT(c.covered_day) * 1.0 / (DATE_DIFF('day', w.first_fill_date, w.obs_end) + 1), 4) AS pdc
FROM windows w LEFT JOIN covered c ON c.patient_id = w.patient_id
GROUP BY w.patient_id, w.first_fill_date, w.obs_end;

-- persistency ends at recorded discontinuation or the first >60d gap after supply runs out, whichever comes first
CREATE OR REPLACE TABLE patient_persistency AS
WITH ordered AS (
  SELECT patient_id, fill_date, supply_end_date,
         LEAD(fill_date) OVER (PARTITION BY patient_id ORDER BY fill_date) AS next_fill
  FROM fact_fill
),
gap_disc AS (
  SELECT patient_id, MIN(supply_end_date + 60) AS gap_disc_date
  FROM ordered
  WHERE next_fill IS NULL OR DATE_DIFF('day', supply_end_date, next_fill) > 60
  GROUP BY patient_id
)
SELECT e.patient_id,
       e.first_fill_date,
       LEAST(COALESCE(e.discontinuation_date, DATE '2026-12-31'),
             COALESCE(g.gap_disc_date, DATE '2026-12-31')) AS persistency_end,
       DATE_DIFF('day', e.first_fill_date,
         LEAST(COALESCE(e.discontinuation_date, DATE '2026-06-30'),
               COALESCE(g.gap_disc_date, DATE '2026-06-30'))) AS days_persisted,
       CASE WHEN e.discontinuation_date IS NOT NULL THEN 'recorded_discontinuation'
            WHEN g.gap_disc_date IS NOT NULL AND g.gap_disc_date <= DATE '2026-06-30' THEN 'gap_60d'
            ELSE 'still_on_therapy' END AS persistency_status
FROM fact_enrollment e LEFT JOIN gap_disc g ON g.patient_id = e.patient_id
WHERE e.first_fill_date IS NOT NULL;

-- fixed-window PDC. denominator is the full 180/365 days from first fill even if the
-- patient quit at day 40. my first version shrank the window and flattered everyone
CREATE OR REPLACE TABLE patient_pdc_fixed AS
WITH windows AS (
  SELECT patient_id, first_fill_date,
         first_fill_date + 179 AS end_180, first_fill_date + 364 AS end_365
  FROM fact_enrollment WHERE first_fill_date IS NOT NULL
),
covered AS (
  SELECT DISTINCT w.patient_id, CAST(d AS DATE) AS covered_day
  FROM windows w
  JOIN fact_fill f ON f.patient_id = w.patient_id
  JOIN generate_series(f.fill_date, f.supply_end_date - 1, INTERVAL 1 DAY) AS g(d) ON TRUE
  WHERE CAST(d AS DATE) BETWEEN w.first_fill_date AND w.end_365
)
SELECT w.patient_id,
  CASE WHEN w.end_180 <= DATE '2026-06-30' THEN
    ROUND(COUNT(CASE WHEN c.covered_day <= w.end_180 THEN 1 END) / 180.0, 4) END AS pdc_180,
  CASE WHEN w.end_365 <= DATE '2026-06-30' THEN
    ROUND(COUNT(c.covered_day) / 365.0, 4) END AS pdc_365
FROM windows w LEFT JOIN covered c ON c.patient_id = w.patient_id
GROUP BY w.patient_id, w.end_180, w.end_365;
