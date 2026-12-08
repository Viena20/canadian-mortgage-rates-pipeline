# SCD Type 2 snapshot

## Why I bothered
`dim_rate_type` holds one row per series: label, category, frequency. None of those are mine to control. The Bank can rename a series whenever it likes, and my own category CASE logic in `stg_rate_types` might change when I change my mind. A plain table would overwrite the old values and every historical report would quietly change meaning. Nobody notices that kind of breakage until someone asks why last quarter's chart moved.

## How it works
`snap_rate_types.sql` is a dbt snapshot:
- `unique_key = series_code`
- `strategy = check`, `check_cols = [series_label, rate_category, frequency]`

Each run, dbt compares the current dimension rows against the snapshot.
When a checked column changes for a series, dbt closes the old version
(sets `dbt_valid_to`) and inserts a new version (`dbt_valid_from` = run
time, `dbt_valid_to` = NULL = current). This is a **Slowly Changing
Dimension Type 2**. Facts can then be joined to the dimension version
that was in effect on the fact's date.

## Try the demo yourself (on a copy, leave the real data alone)
```bash
# 1. copy the project somewhere scratch, excluding .venv and target
# 2. in the copy, build the baseline (models + tests + snapshot)
dbt build --profiles-dir . --project-dir .
#    -> Done. PASS=35 (6 models + 28 tests + 1 snapshot)
# 3. simulate a BoC rename in the copy's CSV only:
sed -i 's/Target for the overnight rate/Overnight rate target (policy)/g' \
  data/silver/mortgage_rates.csv
# 4. re-run the snapshot
dbt snapshot --profiles-dir . --project-dir .
# 5. inspect history in snapshots.snap_rate_types
```

## Verified result (2026-11-20)
After the simulated rename, `snap_rate_types` held 4 rows:
- `V39079` — two versions: "Target for the overnight rate" (closed,
  `dbt_valid_to` set) and "Overnight rate target (policy)" (current).
- `V80691311`, `V80691335` — one current version each, untouched.

Note: run `dbt build` (or `dbt run`) before `dbt snapshot` on a fresh
database — the snapshot reads `stg_rate_types`, which must exist first.

## How to say it in an interview
"I added SCD Type 2 history tracking to the rate-type dimension using a
dbt snapshot with a check strategy. If the source renames a series or a
category changes, the old version is closed with a valid-to timestamp
instead of being overwritten, so historical facts always join to the
dimension version that was current at the time."
