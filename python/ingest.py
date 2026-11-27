"""
Ingest Canadian mortgage / policy rates from the Bank of Canada Valet API.

Source (official, free, no key, no registration):
    https://www.bankofcanada.ca/valet-api-how-to/
    Base URL: https://www.bankofcanada.ca/valet/

Series used — verified live 2026-11-17:
    V80691335  Conventional mortgage, 5-year
               "The interest rate for a 5-year conventional mortgage
               offered by chartered banks in Canada." (weekly)
    V80691311  Prime rate
               "The prime lending rate ... used as a base to determine
               interest rates for loan products." (weekly)
    V39079     Target for the overnight rate (business daily)
               "Also called the policy interest rate." (business daily)

What this script does (Bronze -> Silver, medallion style):
    1. GET observations as JSON from the Valet API.
    2. Write the raw response untouched to data/bronze/ (Bronze layer).
    3. Parse it into a tidy long table:
           observation_date | series_code | series_label | rate_pct | source
       One row per series per date. Weekly and daily series keep their
       own dates — they are NOT joined or interpolated here.
    4. Validate every row (parseable date, numeric rate, plausible range).
       Invalid rows are logged and dropped, never silently fixed.
    5. Incremental load: read the existing Silver file, keep its watermark
       (max observation_date per series), and append ONLY new
       (observation_date, series_code) pairs. Re-running is a safe no-op.
    6. Write Silver as CSV (always) and Parquet (if pyarrow is installed).

Posted rates are list rates, not contract rates and not what any
individual borrower paid. No lender, borrower, loan, or regional data
is invented here — the API returns national series only.

Usage:
    pip install -r requirements.txt
    python3 python/ingest.py --recent 52
    python3 python/ingest.py --start-date 2024-01-01 --end-date 2026-11-17
    python3 python/ingest.py --recent 10 --out-dir data

Exit codes: 0 = success (including "0 new rows"), 1 = API / parse failure.
"""

from __future__ import annotations

import argparse
import json
import logging
import sys
from datetime import datetime, timezone
from pathlib import Path

import pandas as pd
import requests

# ---------------------------------------------------------------------------
# Configuration — the only "magic" in this file is the official series list.
# ---------------------------------------------------------------------------

BASE_URL = "https://www.bankofcanada.ca/valet/observations"
TIMEOUT_SECONDS = 30

# series_code -> human label, as published by the Bank of Canada.
SERIES = {
    "V80691335": "Conventional mortgage, 5-year",
    "V80691311": "Prime rate",
    "V39079": "Target for the overnight rate",
}

# Plausible range check (percent). Anything outside is treated as bad data,
# logged, and dropped — not clamped or imputed.
RATE_MIN_PCT = 0.0
RATE_MAX_PCT = 30.0

SILVER_COLUMNS = ["observation_date", "series_code", "series_label", "rate_pct", "source"]

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
log = logging.getLogger("ingest")


def parse_args() -> argparse.Namespace:
    """Parse CLI args. --recent and --start-date/--end-date are mutually exclusive:
    the Valet API rejects recent_* together with start_date/end_date."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--recent",
        type=int,
        default=52,
        help="Number of most recent observations per series to request (default: 52). "
        "Ignored when --start-date is given.",
    )
    parser.add_argument(
        "--start-date",
        type=str,
        default=None,
        help="Start date YYYY-MM-DD (inclusive). Use with --end-date for a bounded window.",
    )
    parser.add_argument(
        "--end-date",
        type=str,
        default=None,
        help="End date YYYY-MM-DD (inclusive).",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=Path("data"),
        help="Base output directory (default: data). Bronze goes to <out-dir>/bronze, "
        "Silver to <out-dir>/silver.",
    )
    parser.add_argument(
        "--series",
        type=str,
        default=",".join(SERIES),
        help="Comma-separated Valet series codes (default: all three series above).",
    )
    return parser.parse_args()


def fetch_observations(series_codes: list[str], args: argparse.Namespace) -> dict:
    """GET observations from the Valet API. Returns the parsed JSON dict."""
    codes = ",".join(series_codes)
    url = f"{BASE_URL}/{codes}/json"
    params: dict[str, str | int] = {}
    if args.start_date:
        params["start_date"] = args.start_date
        if args.end_date:
            params["end_date"] = args.end_date
    else:
        params["recent"] = args.recent

    log.info("GET %s params=%s", url, params)
    try:
        response = requests.get(url, params=params, timeout=TIMEOUT_SECONDS)
        response.raise_for_status()
    except requests.RequestException as exc:
        log.error("Valet API request failed: %s", exc)
        raise SystemExit(1) from exc

    try:
        payload = response.json()
    except ValueError as exc:
        log.error("Valet API returned non-JSON: %s", exc)
        raise SystemExit(1) from exc

    observations = payload.get("observations", [])
    log.info("API returned %d observation days", len(observations))
    if not observations:
        log.error("API returned 0 observations — nothing to load.")
        raise SystemExit(1)
    return payload


def parse_to_tidy(payload: dict, series_codes: list[str]) -> pd.DataFrame:
    """Flatten Valet JSON into a tidy long table, validating every row.

    Valet returns one dict per date, e.g.
        {"d": "2026-11-11", "V80691335": {"v": "6.19"}, "V80691311": {"v": "4.70"}}
    Daily series (policy rate) and weekly series (mortgage/prime) appear on
    different dates, so the long format is the correct grain — no pivoting
    or forward-filling here. That join belongs in the marts, explicitly.
    """
    rows: list[dict] = []
    rejected = 0

    for obs in payload.get("observations", []):
        raw_date = obs.get("d")
        try:
            obs_date = pd.to_datetime(raw_date).date()
        except (ValueError, TypeError):
            log.warning("Dropping observation with unparseable date: %r", raw_date)
            rejected += 1
            continue

        for code in series_codes:
            entry = obs.get(code)
            if not entry or entry.get("v") in (None, ""):
                # Normal: a weekly series simply has no observation on a
                # daily-series date, and vice versa. Not an error.
                continue
            try:
                rate = float(entry["v"])
            except (ValueError, TypeError):
                log.warning("Dropping non-numeric rate %r for %s on %s", entry.get("v"), code, obs_date)
                rejected += 1
                continue
            if not (RATE_MIN_PCT < rate <= RATE_MAX_PCT):
                log.warning(
                    "Dropping out-of-range rate %.2f%% for %s on %s (expected %.1f-%.1f)",
                    rate, code, obs_date, RATE_MIN_PCT, RATE_MAX_PCT,
                )
                rejected += 1
                continue
            rows.append(
                {
                    "observation_date": obs_date,
                    "series_code": code,
                    "series_label": SERIES.get(code, code),
                    "rate_pct": rate,
                    "source": "Bank of Canada Valet API",
                }
            )

    if rejected:
        log.warning("%d rows rejected by validation (see warnings above)", rejected)
    if not rows:
        log.error("0 valid rows after validation — nothing to load.")
        raise SystemExit(1)

    df = pd.DataFrame(rows, columns=SILVER_COLUMNS)
    # Deduplicate within this batch: one row per (date, series) by construction.
    before = len(df)
    df = df.drop_duplicates(subset=["observation_date", "series_code"], keep="last")
    if len(df) != before:
        log.warning("Dropped %d duplicate (date, series) rows in this batch", before - len(df))
    return df.sort_values(["observation_date", "series_code"]).reset_index(drop=True)


def load_existing_silver(silver_path: Path) -> pd.DataFrame:
    """Read the existing Silver CSV if it exists, else an empty frame.
    This is the watermark source for the incremental load."""
    if not silver_path.exists():
        log.info("No existing Silver file at %s — first load.", silver_path)
        return pd.DataFrame(columns=SILVER_COLUMNS)
    existing = pd.read_csv(silver_path, parse_dates=["observation_date"])
    existing["observation_date"] = pd.to_datetime(existing["observation_date"]).dt.date
    log.info("Existing Silver: %d rows, max date %s", len(existing), existing["observation_date"].max())
    return existing


def main() -> int:
    args = parse_args()
    series_codes = [c.strip() for c in args.series.split(",") if c.strip()]
    unknown = [c for c in series_codes if c not in SERIES]
    if unknown:
        log.warning("Series not in the documented list (labels will fall back to the code): %s", unknown)

    bronze_dir = args.out_dir / "bronze"
    silver_dir = args.out_dir / "silver"
    bronze_dir.mkdir(parents=True, exist_ok=True)
    silver_dir.mkdir(parents=True, exist_ok=True)

    # 1. Fetch + Bronze: keep the raw response untouched, with a timestamp.
    payload = fetch_observations(series_codes, args)
    fetched_at = datetime.now(timezone.utc).isoformat()
    bronze_path = bronze_dir / f"valet_observations_{datetime.now(timezone.utc):%Y%m%d_%H%M%S}.json"
    bronze_path.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    log.info("Bronze written: %s", bronze_path)

    # 2. Parse + validate -> tidy Silver candidate rows.
    new_df = parse_to_tidy(payload, series_codes)
    log.info("Valid new candidate rows from API: %d", len(new_df))

    # 3. Incremental load: only (date, series) pairs not already in Silver.
    silver_csv = silver_dir / "mortgage_rates.csv"
    existing = load_existing_silver(silver_csv)
    if existing.empty:
        combined = new_df
        added = len(new_df)
    else:
        existing_keys = set(zip(existing["observation_date"], existing["series_code"]))
        is_new = [
            (d, c) not in existing_keys
            for d, c in zip(new_df["observation_date"], new_df["series_code"])
        ]
        added = int(sum(is_new))
        combined = pd.concat([existing, new_df[is_new]], ignore_index=True)

    combined = combined.sort_values(["observation_date", "series_code"]).reset_index(drop=True)
    # Final guard: no duplicates survive into Silver, ever.
    combined = combined.drop_duplicates(subset=["observation_date", "series_code"], keep="last")

    # 4. Write Silver: CSV is the source of truth; Parquet is a bonus.
    combined.to_csv(silver_csv, index=False)
    log.info("Silver CSV written: %s (%d rows, %d new)", silver_csv, len(combined), added)
    try:
        combined.to_parquet(silver_dir / "mortgage_rates.parquet", index=False)
        log.info("Silver Parquet written: %s", silver_dir / "mortgage_rates.parquet")
    except Exception as exc:  # pyarrow missing, etc. — CSV already saved.
        log.warning("Parquet write skipped (%s). CSV is complete; install pyarrow for Parquet.", exc)

    # 5. Watermark file: what a scheduler / Fabric pipeline would read next run.
    watermark = {
        "fetched_at_utc": fetched_at,
        "source": "Bank of Canada Valet API",
        "series": series_codes,
        "total_rows": int(len(combined)),
        "rows_added_this_run": added,
        "max_observation_date_by_series": {
            code: str(combined.loc[combined["series_code"] == code, "observation_date"].max())
            for code in series_codes
            if (combined["series_code"] == code).any()
        },
    }
    (silver_dir / "_watermark.json").write_text(json.dumps(watermark, indent=2), encoding="utf-8")
    log.info("Watermark: %s", watermark["max_observation_date_by_series"])
    log.info("Done. %d new rows loaded, %d total rows in Silver.", added, len(combined))
    return 0


if __name__ == "__main__":
    sys.exit(main())
