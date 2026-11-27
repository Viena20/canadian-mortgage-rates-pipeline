-- dim_rate_type.sql — Conformed dimension for the three Valet series.
-- Grain: one row per series_code.
-- Surrogate key: md5(series_code). In Fabric / T-SQL use HASHBYTES('MD5', ...);
-- in Spark use md5(). The key is deterministic so re-runs are idempotent.
-- This is the dimension a Power BI slicer ("Mortgage / Prime / Policy")
-- should use — never filter on the raw series code in a report.

select
    md5(series_code) as rate_type_key,
    series_code,
    series_label,
    rate_category,
    frequency
from {{ ref('stg_rate_types') }}
