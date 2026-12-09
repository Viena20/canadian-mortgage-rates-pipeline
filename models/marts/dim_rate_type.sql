-- dim_rate_type.sql — Rate-type dimension, one row per series VERSION.
-- Built from the SCD Type 2 snapshot (snap_rate_types), not directly
-- from staging, so a label/category change opens a new row instead of
-- rewriting the old one. Facts join point-in-time on
-- [valid_from, valid_to); see fact_mortgage_rates.sql.
--
-- valid_from for the earliest version of each series is backdated to
-- 1900-01-01. dbt stamps dbt_valid_from with the snapshot run time,
-- which is after every observation in this dataset — without the
-- backdating, no historical fact would resolve to any version. The
-- initial load is treated as "true since the beginning of time",
-- which is the standard SCD2 convention.
--
-- Surrogate key: md5(series_code || valid_from). In Fabric / T-SQL use
-- HASHBYTES('MD5', ...); in Spark use md5(). Deterministic, so re-runs
-- are idempotent. This is the dimension a Power BI slicer
-- ("Mortgage / Prime / Policy") should use — never filter on the raw
-- series code in a report. For a current-state slicer, filter
-- valid_to is null.

with versions as (
    select
        series_code,
        series_label,
        rate_category,
        frequency,
        cast(dbt_valid_from as date) as valid_from_raw,
        cast(dbt_valid_to as date) as valid_to,
        row_number() over (
            partition by series_code
            order by dbt_valid_from
        ) as version_number
    from {{ ref('snap_rate_types') }}
)

select
    md5(series_code || '|' || cast(
        case when version_number = 1 then date '1900-01-01' else valid_from_raw end
        as varchar)) as rate_type_key,
    series_code,
    series_label,
    rate_category,
    frequency,
    case when version_number = 1 then date '1900-01-01' else valid_from_raw end as valid_from,
    valid_to
from versions
