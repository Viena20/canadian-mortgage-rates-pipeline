-- stg_rate_types.sql — Staging: one row per Valet series.
-- Labels come from the API response, not from a hand-typed list in SQL.
-- A series can be relabelled over time, so this takes the label from the
-- latest observation per series_code. Picking DISTINCT (code, label)
-- pairs instead would duplicate the grain the day the Bank renames
-- something. Version history is the snapshot's job, not staging's.
-- In Fabric this is a small dimension seed; the mart dim_rate_type
-- adds surrogate keys and the rate_type category (mortgage / prime / policy).

with latest_label as (
    select
        series_code,
        series_label,
        row_number() over (
            partition by series_code
            order by observation_date desc
        ) as _rn
    from {{ ref('stg_rates') }}
)

select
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
from latest_label
where _rn = 1
