-- data_quality/checks.sql — Standalone data-quality checks.
-- Run these against Silver (mortgage_rates) or against the marts by
-- replacing the table name in the FROM clause. Each query returns the
-- COUNT of failing rows. PASS = 0 for every check.
-- If a check returns > 0, do not ship the load: investigate the ingest
-- log first (python/ingest.py logs every rejected row), then fix the
-- source or the parsing — never delete the check.
-- Dialect: standard SQL (DuckDB / Fabric Warehouse / Spark SQL).
-- Replace {{ ref('stg_rates') }} with your table name if not using dbt.

-- Check 1 — Silver is not empty.
-- Expected: 0 failing rows (1 if the load produced nothing).
select 'check_01_silver_not_empty' as check_name,
       case when count(*) = 0 then 1 else 0 end as failing_rows
from {{ ref('stg_rates') }};

-- Check 2 — No NULL dates, series, or rates.
-- Expected: 0
select 'check_02_no_nulls' as check_name,
       count(*) as failing_rows
from {{ ref('stg_rates') }}
where observation_date is null
   or series_code is null
   or rate_pct is null;

-- Check 3 — No duplicate (date, series) pairs (the fact grain).
-- Expected: 0
select 'check_03_no_duplicates' as check_name,
       count(*) as failing_rows
from (
    select observation_date, series_code, count(*) as n
    from {{ ref('stg_rates') }}
    group by observation_date, series_code
    having count(*) > 1
) dupes;

-- Check 4 — Rates in a plausible range (0 <= rate <= 30%).
-- Expected: 0. A Bank of Canada rate outside this range is bad data,
-- not a market move. Zero is allowed: a 0% policy rate is a real
-- (if unhappy) state of the world, and ingest.py accepts it.
select 'check_04_rates_in_range' as check_name,
       count(*) as failing_rows
from {{ ref('stg_rates') }}
where rate_pct < 0 or rate_pct > 30;

-- Check 5 — No future-dated observations.
-- Expected: 0. The API should never return a date after today.
select 'check_05_no_future_dates' as check_name,
       count(*) as failing_rows
from {{ ref('stg_rates') }}
where observation_date > current_date;

-- Check 6 — Only the three documented series are present.
-- Expected: 0. A fourth series means ingest.py changed without a
-- matching update to dim_rate_type / the Power BI slicer.
select 'check_06_known_series_only' as check_name,
       count(*) as failing_rows
from {{ ref('stg_rates') }}
where series_code not in ('V80691335', 'V80691311', 'V39079');

-- Check 7 (fact only) — Every fact row joins to dim_date and dim_rate_type.
-- Run against fact_mortgage_rates. Expected: 0 orphan rows.
-- select 'check_07_fact_orphans' as check_name, count(*) as failing_rows
-- from {{ ref('fact_mortgage_rates') }} f
-- left join {{ ref('dim_date') }} d on f.date_key = d.date_key
-- left join {{ ref('dim_rate_type') }} r on f.rate_type_key = r.rate_type_key
-- where d.date_key is null or r.rate_type_key is null;

-- Check 8 (freshness — run as a scheduled alert, not a load gate) —
-- The latest mortgage-rate observation should be no more than 14 days old.
-- Weekly series publish once a week; a gap > 14 days means the ingest
-- is stale or the API changed. Expected: 0.
-- select 'check_08_freshness' as check_name, count(*) as failing_rows
-- from (select max(observation_date) as max_date from {{ ref('stg_rates') }}
--       where series_code = 'V80691335') m
-- where m.max_date < current_date - interval 14 day;
