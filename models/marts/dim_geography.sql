-- dim_geography.sql — Geography dimension.
-- HONESTY NOTE: the Bank of Canada series in this project are NATIONAL.
-- There is no lender-level or province-level breakdown in the source,
-- so this dimension has exactly ONE row: Canada, national.
-- Do NOT add lender or regional rows with invented rates. A real
-- dim_lender / dim_region only becomes possible with a real lender-level
-- feed (e.g. a CMLS loan-level extract). Until then, this table documents
-- the grain and stays at one row — that is a design decision, not missing data.
-- If a lender feed is added later, add lender_key / lender_name here and
-- join it in fact_mortgage_rates / fact_loan_performance; the fact grain
-- (one row per series per date) would then gain a lender grain explicitly.

select
    1 as geography_key,
    'Canada' as country,
    'Canada — national' as region,
    'National series — no regional split in the Bank of Canada source' as region_note
