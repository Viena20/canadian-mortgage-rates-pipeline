-- dim_date.sql — Kimball date dimension.
-- Grain: one row per calendar date, from the earliest Silver observation
-- to the latest. Surrogate key is YYYYMMDD as an integer (a standard
-- Kimball pattern — stable, human-readable, and portable).
--
-- Dialect note: the date spine and the date-formatting functions branch
-- on target.type below. DuckDB uses generate_series() + strftime();
-- Snowflake uses GENERATOR + DATEADD and TO_CHAR / MONTHNAME / DAYNAME /
-- DAYOFWEEK (DAYNAME returns the abbreviated name on Snowflake).
-- Snowflake quirk (fixed 2026-11-24): GENERATOR's ROWCOUNT must be a
-- literal constant, not a computed expression — passing
-- datediff(...) + 1 fails with SQL compilation error 001015. So the
-- Snowflake spine generates a fixed 10,000-row block (about 27 years
-- of dates) and filters to the observed max_date; the data spans
-- ~100 days, so the constant is far more than enough.
-- Fabric / Spark SQL equivalent: use a numbers table or
--   SELECT DATEADD(day, n, @start) ... ;
-- T-SQL equivalent: a recursive CTE or a tally table.
-- The columns and grain are identical in every dialect.

with bounds as (
    select
        min(observation_date) as min_date,
        max(observation_date) as max_date
    from {{ ref('stg_rates') }}
),

dates as (
{% if target.type == 'snowflake' %}
    select date_day
    from (
        select
            dateadd(day, row_number() over (order by seq4()) - 1, bounds.min_date) as date_day,
            bounds.max_date as max_date
        from bounds,
             table(generator(rowcount => 10000))
    )
    where date_day <= max_date
{% else %}
    select
        cast(d as date) as date_day
    from bounds,
         generate_series(min_date, max_date, interval 1 day) as t(d)
{% endif %}
)

select
{% if target.type == 'snowflake' %}
    cast(to_char(date_day, 'YYYYMMDD') as integer) as date_key,
{% else %}
    cast(strftime(date_day, '%Y%m%d') as integer) as date_key,
{% endif %}
    date_day as full_date,
    extract(year from date_day) as year_number,
    extract(quarter from date_day) as quarter_number,
    extract(month from date_day) as month_number,
{% if target.type == 'snowflake' %}
    monthname(date_day) as month_name,
{% else %}
    strftime(date_day, '%B') as month_name,
{% endif %}
    extract(day from date_day) as day_number,
{% if target.type == 'snowflake' %}
    dayofweek(date_day) as day_of_week_number,
    dayname(date_day) as day_name,
    -- Snowflake dayofweek: 0 = Sunday, 6 = Saturday (same as DuckDB dow).
    case when dayofweek(date_day) in (0, 6) then true else false end as is_weekend
{% else %}
    extract(dow from date_day) as day_of_week_number,
    strftime(date_day, '%A') as day_name,
    -- DuckDB dow: 0 = Sunday, 6 = Saturday.
    case when extract(dow from date_day) in (0, 6) then true else false end as is_weekend
{% endif %}
from dates
