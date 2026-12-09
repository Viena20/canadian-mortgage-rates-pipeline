-- snap_rate_types.sql — SCD Type 2 snapshot of the rate-type dimension.
--
-- Why: series labels, categories and publication frequency are assigned
-- outside this pipeline (Bank of Canada metadata + the CASE logic in
-- stg_rate_types). If any of them change, a plain dimension table would
-- silently overwrite history and every past report would change meaning.
-- The snapshot keeps every version with dbt_valid_from / dbt_valid_to.
--
-- How it's used: dim_rate_type is built from this snapshot, one row per
-- (series_code, version), and fact_mortgage_rates resolves its
-- rate_type_key point-in-time — the version whose [valid_from, valid_to)
-- window contains the observation date. So a fact is always read with
-- the dimension version that was current when it was observed.
--
-- Strategy: check — dbt compares the listed columns row by row and opens
-- a new version only when one of them actually changes.
-- invalidate_hard_deletes: if a series disappears from staging, its open
-- version is closed instead of lingering as current forever.
-- Grain: one row per (series_code, version).

{% snapshot snap_rate_types %}

{{
    config(
      target_schema='snapshots',
      unique_key='series_code',
      strategy='check',
      check_cols=['series_label', 'rate_category', 'frequency'],
      invalidate_hard_deletes=true,
    )
}}

select
    series_code,
    series_label,
    rate_category,
    frequency
from {{ ref('stg_rate_types') }}

{% endsnapshot %}
