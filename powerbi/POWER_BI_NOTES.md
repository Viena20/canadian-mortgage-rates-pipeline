# Power BI notes

Build the semantic model on the gold marts, not on the silver CSV. I keep logic upstream in SQL and Power BI thin: relationships, slicers, presentation measures. The moment business logic starts living in DAX measures scattered across reports, two reports will disagree and both will look right. I've seen that movie at work, it ends with someone exporting to Excel.

## Tables to import

Import the marts. Silver is a working layer, not a model, and bronze JSON in a report is how you end up debugging a chart at 6pm.

| Table | Grain | Role |
|---|---|---|
| `fact_mortgage_rates` | One row per series per observation date | Fact |
| `dim_date` | One row per calendar date | Date dimension — mark as a date table |
| `dim_rate_type` | One row per series | Slicer / legend dimension |
| `dim_geography` | One row: Canada, national | Conformed dimension (see its SQL header) |

## Relationships (all single-direction, fact → dimension)

- `fact_mortgage_rates[date_key]` → `dim_date[date_key]` (many-to-one)
- `fact_mortgage_rates[rate_type_key]` → `dim_rate_type[rate_type_key]` (many-to-one)
- `fact_mortgage_rates[geography_key]` → `dim_geography[geography_key]` (many-to-one)

Mark `dim_date[full_date]` as the date table. Hide all surrogate keys
(`*_key`) from the report view — users should slice by `series_label`,
`rate_category`, year, and month, never by a hash key.

## Measures (DAX)

These are presentation measures only. Spreads and averages that need a
window or a same-date join already live in SQL (`spread_vs_policy_pp`,
`spread_vs_prime_pp` in the fact). Do not recompute them in DAX.

```dax
-- Latest 5-year mortgage rate (the headline number)
Latest 5Y Mortgage Rate =
VAR LatestDate =
    CALCULATE ( MAX ( fact_mortgage_rates[observation_date] ),
        dim_rate_type[series_code] = "V80691335" )
RETURN
    CALCULATE (
        MAX ( fact_mortgage_rates[rate_pct] ),
        dim_rate_type[series_code] = "V80691335",
        fact_mortgage_rates[observation_date] = LatestDate
    )

-- Latest policy rate
Latest Policy Rate =
VAR LatestDate =
    CALCULATE ( MAX ( fact_mortgage_rates[observation_date] ),
        dim_rate_type[series_code] = "V39079" )
RETURN
    CALCULATE (
        MAX ( fact_mortgage_rates[rate_pct] ),
        dim_rate_type[series_code] = "V39079",
        fact_mortgage_rates[observation_date] = LatestDate
    )

-- Latest spread, 5-year mortgage minus policy (percentage points).
-- The column spread_vs_policy_pp is already in SQL; this measure just
-- surfaces its latest value. Use the SQL column in a visual, not a
-- re-derived DAX spread, so the report and the warehouse agree.
Latest 5Y Spread vs Policy (pp) =
VAR LatestDate =
    CALCULATE ( MAX ( fact_mortgage_rates[observation_date] ),
        dim_rate_type[series_code] = "V80691335" )
RETURN
    CALCULATE (
        MAX ( fact_mortgage_rates[spread_vs_policy_pp] ),
        dim_rate_type[series_code] = "V80691335",
        fact_mortgage_rates[observation_date] = LatestDate
    )

-- 12-week average 5-year mortgage rate (smoothing a weekly series)
12W Avg 5Y Mortgage Rate =
CALCULATE (
    AVERAGE ( fact_mortgage_rates[rate_pct] ),
    dim_rate_type[series_code] = "V80691335",
    DATESINPERIOD ( dim_date[full_date], MAX ( dim_date[full_date] ), -12, WEEK )
)

-- Change vs 12 weeks ago (percentage points) — useful on a card visual
5Y Change vs 12W Ago (pp) =
[Latest 5Y Mortgage Rate]
    - CALCULATE (
        MAX ( fact_mortgage_rates[rate_pct] ),
        dim_rate_type[series_code] = "V80691335",
        dim_date[full_date]
            = MAX ( dim_date[full_date] ) - 84
    )
```

Notes on the DAX above:

- Weekly and daily series have **different observation dates**. A visual that
  puts the mortgage rate and the policy rate on the same date axis will show
  gaps — that is correct. Do not forward-fill the policy rate in Power Query
  to "fix" the gaps; the SQL fact already handles same-date spreads with an
  explicit LEFT JOIN and NULLs where no same-date policy observation exists.
- Format all rates as percentages with two decimals, spreads as numbers
  with two decimals and a "pp" suffix in the visual title — not by changing
  the stored values (they are stored as e.g. `6.19`, meaning 6.19%).
- If a measure returns blank, check the slicer first: filtering to
  `rate_category = "mortgage"` correctly blanks the policy measures.

## Visuals to build (one page is enough for a portfolio review)

1. **Line chart** — `dim_date[full_date]` on the axis, `rate_pct` by
   `dim_rate_type[series_label]`. Shows the three series diverging over time.
2. **Cards (top row)** — Latest 5Y Mortgage Rate, Latest Policy Rate,
   Latest 5Y Spread vs Policy (pp). One glance = the story.
3. **Line chart** — `spread_vs_policy_pp` for the 5-year series only.
   This is the "mortgage analytics" view: how far mortgage pricing sits
   above the policy rate.
4. **Slicer** — `dim_rate_type[rate_category]` and `dim_date[year_number]`.
5. **Footnote (text box, on the page)** — "Source: Bank of Canada Valet API.
   Posted rates are list rates, not contract rates. National series only."

## Row-level security (RLS) — note for the CMLS conversation

This public project has no RLS because the data is public and national.
In a CMLS setting the same model would add RLS on the geography / client
dimension (e.g. internal vs client extracts) — the posting's "manage access
control, data sharing with internal teams and external partners" maps to
RLS roles on `dim_geography` / a future `dim_lender`, not to hiding rows
in DAX. Mention that in an interview; do not fake an RLS implementation
on public data.

## What not to do

- Do not build the model on Bronze JSON or on a Power Query web call to
  the API. The API call belongs in the pipeline (`python/ingest.py`),
  with a watermark and a Bronze copy — not in a report refresh.
- Do not add a lender slicer. There is no lender data in this project.
  A lender slicer with invented values would be fabrication.
