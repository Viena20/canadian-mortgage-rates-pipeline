-- fact_mortgage_rates.sql — Fact table (Gold).
-- Grain: one row per (observation_date, series_code).
-- This is the table Power BI should consume. The spreads are computed
-- here, in tested SQL, not in a DAX measure.
--
-- The one rule worth repeating: a spread exists only when the reference
-- rate exists on the SAME date. Weekly mortgage vs daily policy means
-- some dates have no reference observation; the spread is then NULL.
-- Forward-filling would invent a number and then forget it was
-- invented. A NULL spread is honest.
--
-- rate_type_key is resolved point-in-time against dim_rate_type: the
-- series version whose [valid_from, valid_to) window contains the
-- observation date. A label change therefore never rewrites what a
-- past fact row meant.

with base as (
    select
        observation_date,
        series_code,
        rate_pct
    from {{ ref('stg_rates') }}
),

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
    md5(cast(j.observation_date as varchar) || '|' || j.series_code) as mortgage_rate_key,
{% if target.type == 'snowflake' %}
    cast(to_char(j.observation_date, 'YYYYMMDD') as integer) as date_key,
{% else %}
    cast(strftime(j.observation_date, '%Y%m%d') as integer) as date_key,
{% endif %}
    d.rate_type_key,
    1 as geography_key,
    j.observation_date,
    j.series_code,
    j.rate_pct,
    j.policy_rate_pct,
    j.prime_rate_pct,
    j.spread_vs_policy_pp,
    j.spread_vs_prime_pp
from joined j
left join {{ ref('dim_rate_type') }} d
    on d.series_code = j.series_code
   and j.observation_date >= d.valid_from
   and (d.valid_to is null or j.observation_date < d.valid_to)
