import duckdb
from pathlib import Path
base = Path(__file__).parent
con = duckdb.connect()
con.execute(f"SET file_search_path='{base}'")
# read_csv paths in SQL are relative to cwd; run from base
import os; os.chdir(base)
con.execute(open("psp_models.sql").read())

def q(title, sql):
    print("\n##", title)
    rows = con.execute(sql).fetchall()
    cols = [d[0] for d in con.description]
    print(" | ".join(cols))
    for r in rows: print(" | ".join(str(x) for x in r))
    return rows

q("DQ checks (expect 0 failures)", """
SELECT 'fill_grain_dup' AS check_name, COUNT(*) AS failures FROM (SELECT patient_id, fill_date, COUNT(*) c FROM fact_fill GROUP BY 1,2 HAVING c>1)
UNION ALL SELECT 'orphan_fill_patient', COUNT(*) FROM fact_fill f LEFT JOIN dim_patient p USING(patient_id) WHERE p.patient_id IS NULL
UNION ALL SELECT 'pdc_out_of_bounds', COUNT(*) FROM patient_pdc_fixed WHERE (pdc_180 IS NOT NULL AND (pdc_180 < 0 OR pdc_180 > 1)) OR (pdc_365 IS NOT NULL AND (pdc_365 < 0 OR pdc_365 > 1))
UNION ALL SELECT 'funnel_nonmonotonic', COUNT(*) FROM fact_enrollment WHERE benefits_verification_date < enrollment_date OR (copay_decision_date IS NOT NULL AND copay_decision_date < benefits_verification_date) OR (first_fill_date IS NOT NULL AND first_fill_date < enrollment_date)
UNION ALL SELECT 'disc_before_first_fill', COUNT(*) FROM fact_enrollment WHERE discontinuation_date IS NOT NULL AND first_fill_date IS NOT NULL AND discontinuation_date < first_fill_date
UNION ALL SELECT 'ae_negative_delay', COUNT(*) FROM stg_ae WHERE CAST(report_delay_hours AS INTEGER) < 0
""")

q("Enrollment funnel by program", """
SELECT p.program_id, COUNT(*) AS enrolled,
  SUM(CASE WHEN e.first_fill_date IS NOT NULL THEN 1 ELSE 0 END) AS started_therapy,
  ROUND(100.0*SUM(CASE WHEN e.first_fill_date IS NOT NULL THEN 1 ELSE 0 END)/COUNT(*),1) AS start_rate_pct,
  ROUND(MEDIAN(e.days_to_first_fill),1) AS median_days_to_first_fill
FROM dim_patient p JOIN fact_enrollment e USING(patient_id) GROUP BY 1 ORDER BY 1
""")

q("Copay impact on therapy start", """
SELECT copay_status, COUNT(*) AS patients,
  ROUND(100.0*SUM(CASE WHEN first_fill_date IS NOT NULL THEN 1 ELSE 0 END)/COUNT(*),1) AS start_rate_pct
FROM fact_enrollment GROUP BY 1 ORDER BY 2 DESC
""")

q("Adherence: fixed-window PDC-180 / PDC-365 by program", """
SELECT p.program_id,
  COUNT(c.pdc_180) AS n_180, ROUND(AVG(c.pdc_180),3) AS avg_pdc_180,
  ROUND(100.0*SUM(CASE WHEN c.pdc_180>=0.8 THEN 1 ELSE 0 END)/COUNT(c.pdc_180),1) AS pct_adherent_180,
  COUNT(c.pdc_365) AS n_365, ROUND(AVG(c.pdc_365),3) AS avg_pdc_365,
  ROUND(100.0*SUM(CASE WHEN c.pdc_365>=0.8 THEN 1 ELSE 0 END)/COUNT(c.pdc_365),1) AS pct_adherent_365
FROM patient_pdc_fixed c JOIN dim_patient p USING(patient_id) GROUP BY 1 ORDER BY 1
""")

q("Persistency 6/12m (cohort-corrected: only patients with full follow-up window)", """
SELECT p.program_id,
  SUM(CASE WHEN pp.first_fill_date + 180 <= DATE '2026-06-30' THEN 1 ELSE 0 END) AS n_6m_eligible,
  ROUND(100.0*SUM(CASE WHEN pp.first_fill_date + 180 <= DATE '2026-06-30' AND pp.days_persisted>=180 THEN 1 ELSE 0 END)
        / NULLIF(SUM(CASE WHEN pp.first_fill_date + 180 <= DATE '2026-06-30' THEN 1 ELSE 0 END),0),1) AS pct_persist_6m,
  SUM(CASE WHEN pp.first_fill_date + 365 <= DATE '2026-06-30' THEN 1 ELSE 0 END) AS n_12m_eligible,
  ROUND(100.0*SUM(CASE WHEN pp.first_fill_date + 365 <= DATE '2026-06-30' AND pp.days_persisted>=365 THEN 1 ELSE 0 END)
        / NULLIF(SUM(CASE WHEN pp.first_fill_date + 365 <= DATE '2026-06-30' THEN 1 ELSE 0 END),0),1) AS pct_persist_12m
FROM patient_persistency pp JOIN dim_patient p USING(patient_id) GROUP BY 1 ORDER BY 1
""")

q("Discontinuation reasons", """
SELECT discontinuation_reason, COUNT(*) AS patients FROM fact_enrollment
WHERE discontinuation_reason IS NOT NULL GROUP BY 1 ORDER BY 2 DESC
""")

q("AE reporting timeliness (24h standard)", """
SELECT COUNT(*) AS ae_reports,
  ROUND(100.0*SUM(CASE WHEN CAST(report_delay_hours AS INTEGER)<=24 THEN 1 ELSE 0 END)/COUNT(*),1) AS pct_within_24h,
  ROUND(MEDIAN(CAST(report_delay_hours AS INTEGER)),1) AS median_delay_hours
FROM stg_ae
""")

q("Case-manager caseload vs adherence", """
SELECT p.case_manager_id, COUNT(DISTINCT p.patient_id) AS patients,
  ROUND(AVG(c.pdc),3) AS avg_pdc
FROM dim_patient p LEFT JOIN patient_coverage c USING(patient_id)
GROUP BY 1 ORDER BY 2 DESC LIMIT 5
""")

q("Risk-score population (scored = started therapy; no first fill = not scored)", """
SELECT
  SUM(CASE WHEN first_fill_date IS NOT NULL THEN 1 ELSE 0 END) AS scored_patients,
  SUM(CASE WHEN first_fill_date IS NULL THEN 1 ELSE 0 END) AS excluded_no_first_fill
FROM fact_enrollment
""")

q("Drop-off risk score validation (rule-based, early signals only)", """
WITH first_gap AS (
  -- gap after the first fill's supply runs out. One-fill patients have no
  -- next fill, so their gap runs to discontinuation (or the observation
  -- end, 2026-06-30) instead of silently scoring 0.
  SELECT t.patient_id,
    CASE WHEN t.next_fill IS NOT NULL
      THEN DATE_DIFF('day', t.supply_end_date, t.next_fill)
      ELSE DATE_DIFF('day', t.supply_end_date,
             LEAST(COALESCE(e.discontinuation_date, DATE '2026-06-30'), DATE '2026-06-30'))
    END AS gap1
  FROM (
    SELECT patient_id, supply_end_date, LEAD(fill_date) OVER (PARTITION BY patient_id ORDER BY fill_date) AS next_fill,
           ROW_NUMBER() OVER (PARTITION BY patient_id ORDER BY fill_date) AS rn FROM fact_fill) t
  JOIN fact_enrollment e USING(patient_id)
  WHERE t.rn=1
),
touch_rate AS (
  -- early window only: touchpoints within 90 days after first fill.
  -- Full-history rates leak the future (a patient who quit at day 40
  -- stops missing calls because the calls stop).
  SELECT t.patient_id, AVG(CASE WHEN t.status='missed' THEN 1.0 ELSE 0 END) AS missed_rate, COUNT(*) AS touches
  FROM stg_touch t
  JOIN fact_enrollment e USING(patient_id)
  WHERE e.first_fill_date IS NOT NULL
    AND CAST(t.touch_date AS DATE) BETWEEN e.first_fill_date AND e.first_fill_date + 90
  GROUP BY 1
),
ae_early AS (
  SELECT DISTINCT a.patient_id FROM stg_ae a JOIN fact_enrollment e USING(patient_id)
  WHERE CAST(a.event_date AS DATE) <= e.first_fill_date + 90
),
signals AS (
  SELECT p.patient_id,
    (CASE WHEN e.copay_status='denied' THEN 2 ELSE 0 END)
    + (CASE WHEN COALESCE(fg.gap1,0) > 10 THEN 2 WHEN COALESCE(fg.gap1,0) > 4 THEN 1 ELSE 0 END)
    + (CASE WHEN COALESCE(tr.missed_rate,0) > 0.25 THEN 2 WHEN COALESCE(tr.missed_rate,0) > 0.12 THEN 1 ELSE 0 END)
    + (CASE WHEN ae.patient_id IS NOT NULL THEN 1 ELSE 0 END)
    + (CASE WHEN p.enrollment_channel='Patient self-enroll' THEN 1 ELSE 0 END) AS risk_score
  FROM dim_patient p
  JOIN fact_enrollment e USING(patient_id)
  LEFT JOIN first_gap fg USING(patient_id)
  LEFT JOIN touch_rate tr USING(patient_id)
  LEFT JOIN ae_early ae USING(patient_id)
  WHERE e.first_fill_date IS NOT NULL
)
SELECT CASE WHEN risk_score>=4 THEN 'high' WHEN risk_score>=2 THEN 'medium' ELSE 'low' END AS risk_band,
  COUNT(*) AS patients,
  ROUND(100.0*SUM(CASE WHEN pp.persistency_status<>'still_on_therapy' THEN 1 ELSE 0 END)/COUNT(*),1) AS pct_discontinued,
  ROUND(AVG(c.pdc_180),3) AS avg_pdc_180
FROM signals s
JOIN patient_persistency pp USING(patient_id)
LEFT JOIN patient_pdc_fixed c USING(patient_id)
GROUP BY 1 ORDER BY 3 DESC
""")

q("Program ROI proxy: copay spend per retained patient-month", """
SELECT p.program_id,
  ROUND(SUM(c.covered_days)/30.44,0) AS retained_patient_months,
  ROUND(SUM(COALESCE(cp.approved_amount_cad,0)),0) AS copay_spend_cad,
  ROUND(SUM(COALESCE(cp.approved_amount_cad,0)) / NULLIF(SUM(c.covered_days)/30.44,0),2) AS copay_per_retained_month
FROM dim_patient p
JOIN patient_coverage c USING(patient_id)
LEFT JOIN (SELECT patient_id, SUM(CAST(approved_amount_cad AS DOUBLE)) AS approved_amount_cad FROM stg_copay GROUP BY 1) cp USING(patient_id)
GROUP BY 1 ORDER BY 1
""")
