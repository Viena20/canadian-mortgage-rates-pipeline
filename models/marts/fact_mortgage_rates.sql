-- fact_mortgage_rates.sql — Fact table (Gold).
-- Grain: one row per (observation_date, series_code).
-- This is the table Power BI should consume. All business logic that
-- used to live in DAX / Power Query lives here, upstream, where it can
-- be tested: the spreads are computed in SQL, not in a measure.
--
-- Measures stored as columns:
--   rate_pct            — the observed rate for that series on that date.
--   spread_vs_policy_pp — rate minus the policy rate on the same date.
--                         NULL for the policy series itself, and NULL when
--                         no policy observation exists for that date
--                         (weekly vs daily frequencies — do NOT forward-fill
--                         silently; a NULL spread is honest).
--   spread_vs_prime_pp  — rate minus prime on the same date (same NULL rule).
--
-- Surrogate keys join to dim_date / dim_rate_type / dim_geography.
-- In Fabric / T-SQL, replace md5() with HASHBYTES('MD5', ...) and
-- strftime() with FORMAT() — see dim_date.sql header.

with base as (
    select
        observation_date,
        series_code,
        rate_pct
    from {{ ref('stg_rates') }}
),

-- Policy and prime on the same date, for spread calculation.
-- A LEFT JOIN is deliberate: a weekly mortgage observation dated
-- 2026-11-11 has no policy observation that day if the policy series
-- did not publish — the spread is then NULL, not an invented value.
reference_rates as (
    select
        observation_date,
        max(case when series_code = 'V39079' then rate_pct end) as policy_rate_pct,
        max(case when series_code = 'V80691311' then rate_pct end) as prime_rate_pct
    from base
    group by observation_date
),

joined as (
    select
        b.observation_date,
        b.series_code,
        b.rate_pct,
        r.policy_rate_pct,
        r.prime_rate_pct,
        case
            when b.series_code = 'V39079' then null
            else b.rate_pct - r.policy_rate_pct
        end as spread_vs_policy_pp,
        case
            when b.series_code = 'V80691311' then null
            else b.rate_pct - r.prime_rate_pct
        end as spread_vs_prime_pp
    from base b
    left join reference_rates r
        on b.observation_date = r.observation_date
)

select
    md5(cast(observation_date as varchar) || '|' || series_code) as mortgage_rate_key,
{% if target.type == 'snowflake' %}
    cast(to_char(observation_date, 'YYYYMMDD') as integer) as date_key,
{% else %}
    cast(strftime(observation_date, '%Y%m%d') as integer) as date_key,
{% endif %}
    md5(series_code) as rate_type_key,
    1 as geography_key,
    observation_date,
    series_code,
    rate_pct,
    policy_rate_pct,
    prime_rate_pct,
    spread_vs_policy_pp,
    spread_vs_prime_pp
from joined
