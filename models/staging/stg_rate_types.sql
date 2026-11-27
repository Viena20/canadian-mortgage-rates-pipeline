-- stg_rate_types.sql — Staging: one row per Valet series.
-- Derived from the distinct series in Silver, so a new series added to
-- ingest.py flows through automatically. Labels come from the API
-- response, not from a hand-typed list in SQL.
-- In Fabric this is a small dimension seed; the mart dim_rate_type
-- adds surrogate keys and the rate_type category (mortgage / prime / policy).

select distinct
    series_code,
    series_label,
    case
        when series_code = 'V80691335' then 'mortgage'
        when series_code = 'V80691311' then 'prime'
        when series_code = 'V39079' then 'policy'
        else 'other'
    end as rate_category,
    -- Weekly series publish once a week; the policy rate is business-daily.
    -- Keep the distinction explicit — do not join them as if they were daily.
    case
        when series_code = 'V39079' then 'business_daily'
        else 'weekly'
    end as frequency
from {{ ref('stg_rates') }}
