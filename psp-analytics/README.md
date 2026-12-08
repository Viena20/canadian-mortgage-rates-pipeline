# Patient Support Program (PSP) Analytics — Access, Adherence & Drop-off Risk

**Synthetic dataset, built for portfolio purposes. No real patient data.**
Modelled on public Patient Support Program operating concepts used by Canadian PSP
providers (enrollment → benefits verification → copay decision → first fill →
adherence/persistency → discontinuation), with data unified across CRM-style
enrollment records, pharmacy dispensing, copay claims, patient touchpoints, and
adverse-event reports — the same source families a PSP analytics platform
(e.g., a "single source of truth" over CRM + pharmacy + clinic + copay) joins.

## What it demonstrates
- Star-schema dimensional modeling over multi-source program data (SQL)
- Governed metric definitions: enrollment funnel conversion, time-to-therapy,
  fixed-window PDC adherence, 60-day-gap persistency, AE 24h reporting compliance,
  copay spend per retained patient-month (ROI proxy)
- A rule-based drop-off risk score built only from early signals, validated
  against observed discontinuation (monotonic risk bands)
- Data-quality gate: 6 checks (grain, orphans, PDC bounds, funnel monotonicity,
  discontinuation ordering, AE delay sanity) — all pass

## Data (seeded generator, `generate_psp_data.py`)
1,230 synthetic patients · 3 specialty programs · 18 months (Jan 2025–Jun 2026)
6,755 dispensing records · 989 copay decisions · 13,257 touchpoints · 316 AE reports.
Patients follow latent adherence segments (adherent / declining / early-drop);
the segment label is used only to validate the risk score, never as a model input.

## Metric definitions (the governed layer)
- **Time-to-therapy**: days from enrollment to first fill (median).
- **PDC-180 / PDC-365**: covered days (distinct days with supply on hand, overlaps
  carried forward) divided by the fixed 180/365-day window from first fill —
  denominator does not shrink at discontinuation. Adherent = PDC ≥ 0.80.
  Only patients whose full window is observable are included.
- **Persistency**: days from first fill to recorded discontinuation or the first
  >60-day gap after supply end, whichever is earlier. 6/12-month rates are
  cohort-corrected (denominator = patients with a fully observable window).
- **Drop-off risk score** (early signals only): copay denied +2; first refill
  late >10d +2 (>4d +1); missed-touchpoint rate >25% +2 (>12% +1);
  adverse event in first 90 days +1; patient self-enrollment +1.

## Results on the synthetic data (DuckDB-verified, `run_analysis.py`)
- Therapy start rate: **78–80%** by program; median time-to-therapy **10 days**
- Copay approval lifts start rate: **85.7%** approved vs **56.4%** denied
- Adherence: PDC-180 adherent ≈ **67%**; PDC-365 adherent **47–55%**
- Persistency: **81–86%** at 6 months, **~70%** at 12 months (cohort-corrected)
- AE reporting: **84.8%** within 24h (median delay 14h)
- Risk bands vs observed discontinuation: high **35.3%** · medium **23.4%** · low **19.9%**
- Copay spend per retained patient-month: **$62–$106 CAD** by program

## Run it
```bash
python3 generate_psp_data.py
python3 run_analysis.py   # DuckDB; SQL is Snowflake-portable with minor date-function swaps
```

## Honest limitations
Synthetic data with documented generation parameters; effect sizes are illustrative,
not clinical evidence. PDC here assumes fills equal consumption and ignores
hospitalization immeasurable time. The risk score is a transparent rule set for
triage, not a trained predictive model.
