-- stg_rates.sql — Staging: typed, deduplicated view over Silver.
-- Grain: one row per (observation_date, series_code).
-- No business logic here: no spreads, no averages, no forward-filling.
-- Those belong in the marts, where they are tested and documented.
-- Dialect: dbt / DuckDB. In Fabric, replace the source() reference with the
-- Lakehouse table reference; the SELECT logic is unchanged.

with source_data as (
    select
        cast(observation_date as date) as observation_date,
        cast(series_code as varchar) as series_code,
        cast(series_label as varchar) as series_label,
        cast(rate_pct as double) as rate_pct,
        cast(source as varchar) as source_system
    from {{ source('silver', 'mortgage_rates') }}
),

deduplicated as (
    select
        observation_date,
        series_code,
        series_label,
        rate_pct,
        source_system,
        -- Silver has no ingested_at column, so duplicates are broken by
        -- rate_pct: the lowest rate wins. Deterministic, so re-runs are
        -- idempotent. Conflicting duplicates are rare by construction —
        -- ingest.py dedupes keep-last within a batch and logs every
        -- rejected row — so a conflict here means the API revised a
        -- published value across batches; the ingest log is where to look.
        row_number() over (
            partition by observation_date, series_code
            order by rate_pct
        ) as _rn
    from source_data
)

select
    observation_date,
    series_code,
    series_label,
    rate_pct,
    source_system
from deduplicated
where _rn = 1
