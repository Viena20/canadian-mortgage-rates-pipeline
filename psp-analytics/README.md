# Patient support program analytics (synthetic data, real metric definitions)

I wanted to understand how patient support programs actually get measured, so I built one. Not a real one. The patients are made up, I generated them with a seeded Python script, and every parameter is sitting in `generate_psp_data.py` where you can argue with it.

What I cared about was the metric layer. PSP reporting joins enrollment records, pharmacy dispensing, copay decisions, patient touchpoints and adverse-event reports, and then someone has to answer: how many patients actually started therapy, how long did it take, are they staying on it, and who's about to drop off. Those questions have standard definitions in pharma analytics and I wanted to implement them properly instead of vibes.

## The definitions I refused to fudge

**PDC with a fixed denominator.** Proportion of days covered over 180 or 365 days from first fill. The denominator stays 180 even if the patient quits at day 40. The lazy version shrinks the window at discontinuation and suddenly everyone looks adherent. That version is cheating and it's everywhere. Mine doesn't shrink. Covered days are distinct calendar days with supply on hand: an early refill's overlapping days count once and do not extend coverage (I don't model stockpiling), adherent means PDC ≥ 0.80.

**Persistency with a 60-day gap rule, cohort-corrected.** A patient counts as discontinued at their recorded stop date or after a gap over 60 days past supply end. And the 6/12-month rates only include patients whose full window is actually observable. My first version didn't correct for that and produced a 12-month persistency of 23%, which was really measuring "enrolled recently" more than "quit therapy". Fixed it. It now reads about 70% at 12 months, which at least means what it says.

**Time-to-therapy** is enrollment to first fill, median. Simple. The interesting part is what moves it.

## What came out

1,230 synthetic patients, 3 specialty programs, 18 months. DuckDB runs the whole thing, `run_analysis.py` prints everything below, and the 6 data-quality checks all pass (grain, orphan keys, PDC bounds, funnel ordering, discontinuation ordering, AE delays).

- Therapy start rate 76–80% by program. Median time-to-therapy 10 days.
- Copay approval is the whole ballgame for starting: 85.7% of approved patients start therapy, 56.4% of denied ones do. If I ran a real program I'd spend my time on the denied-and-never-started list before touching anything else.
- Adherence decays the way you'd expect: ~67% adherent at 180 days, 47–55% at 365. The 365 number is the honest one to quote and the less flattering one, which is usually how you can tell.
- Adverse events: 84.8% reported within 24 hours, median delay 14 hours. The other 15% is where I'd go looking first in a real audit.
- Copay spend per retained patient-month lands between $62 and $106 CAD depending on program. Crude ROI proxy, I know. It's a denominator with a pulse, not a finance model.

## The drop-off score, and its limits

I built a small rule-based score from early signals only: copay denied, first refill late, missed touchpoints, an adverse event in the first 90 days, self-enrollment. "Early" now means what it says — the missed-touchpoint rate counts only touchpoints within 90 days after first fill, and the first-refill gap for a one-fill patient runs to their discontinuation date instead of silently scoring zero. My first version used the full-history touchpoint rate, which leaks the future: a patient who quit at day 40 stops missing calls because the calls stop, so the score was partly reading the outcome. I caught that and fixed it on 2026-12-08. Patients who never started therapy (269 of 1,230) aren't scored at all; the score only ranks the 961 who filled at least once. The generator's hidden adherence segment is never an input, it's only there so I can check the score against something.

It separates, modestly: high band 37.8% discontinued (37 patients), medium 22.3% (314), low 20.0% (610). Monotonic, not magic. And if I'm honest about which inputs do the work in this synthetic data: almost all of it is the first-refill gap. Patients whose first gap landed at 5–10 days discontinued at 39%, and one-fill patients at 35%. The >10-day band the score weights most heavily is actually weaker (19%) — a long first gap followed by a refill is mostly my "declining" patients still hanging on. Copay-denied starters discontinued a bit more (32% vs 21%) but on only 66 patients, so I wouldn't bet on it. Missed touchpoints, early adverse events, and self-enrollment carry no meaningful lift here — my generator made them independent of discontinuation, so in this dataset they're noise wearing a plausible costume. In a real program they'd be worth testing; here I keep them in the score and say plainly that they earn nothing. A real program would train a model on real outcomes and probably beat this. But a transparent score a case manager can read in ten seconds has its own value, and I'd rather ship that than a black box nobody trusts enough to act on.

## Run it

```bash
python3 generate_psp_data.py
python3 run_analysis.py
```

SQL is in `psp_models.sql`. It runs on DuckDB; moving it to Snowflake is mostly swapping date functions, the logic doesn't change.

## Where this is weak

Synthetic patients behave the way I told them to, so effect sizes here prove the arithmetic works, not that copay approval causes anything in the real world. PDC assumes a filled prescription gets taken, which anyone who's met a human knows is generous. Hospital days aren't modelled. I kept the limitations in the open because the alternative, a synthetic project dressed up as insight, helps nobody in an interview.

Yuchen Zhang. I do BI and data solutions at PCL Construction; this is me teaching myself healthcare program analytics in public.
