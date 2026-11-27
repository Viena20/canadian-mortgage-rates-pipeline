-- snap_rate_types.sql — SCD Type 2 snapshot of the rate-type dimension.
--
-- Why: series labels, categories and publication frequency are assigned
-- outside this pipeline (Bank of Canada metadata + the CASE logic in
-- stg_rate_types). If any of them change, a plain dimension table would
-- silently overwrite history and every past report would change meaning.
-- The snapshot keeps every version with dbt_valid_from / dbt_valid_to so
-- a fact can always be read with the dimension version that was current
-- on its observation date.
--
-- Strategy: check — dbt compares the listed columns row by row and opens
-- a new version only when one of them actually changes.
-- Grain: one row per (series_code, version).

{% snapshot snap_rate_types %}

{{
    config(
      target_schema='snapshots',
      unique_key='series_code',
      strategy='check',
      check_cols=['series_label', 'rate_category', 'frequency'],
    )
}}

select
    series_code,
    series_label,
    rate_category,
    frequency
from {{ ref('stg_rate_types') }}

{% endsnapshot %}
