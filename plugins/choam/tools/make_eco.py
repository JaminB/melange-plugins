#!/usr/bin/env python3
"""Write tools/data/eco_2026_2027.json, the bundled economic calendar for ECO.

Two kinds of row, told apart by "st":
  official  the date is published by the institution (FOMC, ECB and BoE decision days). Source: the calendar page.
  est       the agency's schedule page is the source, the date here is its usual pattern (BLS and BEA publish their
            exact dates a year ahead; with a FRED key the app replaces them from fred-api releases/dates). ECO draws an
            estimated date with a "~" and the status line says so.
No row carries an actual value: actuals only ever come from FRED at run time.

  python tools/make_eco.py
"""
import datetime as dt
import json
from pathlib import Path

OUT = Path(__file__).resolve().parent / "data" / "eco_2026_2027.json"
D = dt.date

SRC = {
    "fomc": "https://www.federalreserve.gov/monetarypolicy/fomccalendars.htm",
    "ecb": "https://www.ecb.europa.eu/press/calendars/mgcgc/html/index.en.html",
    "boe": "https://www.bankofengland.co.uk/monetary-policy/upcoming-mpc-dates",
    "empsit": "https://www.bls.gov/schedule/news_release/empsit.htm",
    "cpi": "https://www.bls.gov/schedule/news_release/cpi.htm",
    "ppi": "https://www.bls.gov/schedule/news_release/ppi.htm",
    "gdp": "https://www.bea.gov/news/schedule",
    "pce": "https://www.bea.gov/news/schedule",
    "retail": "https://www.census.gov/economic-indicators/calendar-listview.html",
}

FOMC = ["2026-01-28", "2026-03-18", "2026-04-29", "2026-06-17", "2026-07-29", "2026-09-16", "2026-10-28",
        "2026-12-09", "2027-01-27", "2027-03-17", "2027-04-28", "2027-06-16", "2027-07-28", "2027-09-22",
        "2027-10-27", "2027-12-08"]
ECB = ["2026-02-05", "2026-03-19", "2026-04-30", "2026-06-11", "2026-07-23", "2026-09-10", "2026-10-29", "2026-12-17"]
BOE = ["2026-02-05", "2026-03-19", "2026-04-30", "2026-06-18", "2026-07-30", "2026-09-17", "2026-11-05", "2026-12-17"]


def next_weekday(d):
    while d.weekday() >= 5:
        d += dt.timedelta(days=1)
    return d


def month_add(y, m, n):
    t = y * 12 + (m - 1) + n
    return t // 12, t % 12 + 1


def empsit_date(y, m):
    """The reference week holds the 12th (Sunday to Saturday); release is the third Friday after it ends."""
    d12 = D(y, m, 12)
    sat = d12 + dt.timedelta(days=(5 - d12.weekday()) % 7)
    return sat + dt.timedelta(days=20)


def last_weekday(y, m, wd):
    ny, nm = month_add(y, m, 1)
    d = D(ny, nm, 1) - dt.timedelta(days=1)
    while d.weekday() != wd:
        d -= dt.timedelta(days=1)
    return d


def row(d, t, tz, cc, ev, per, imp, st, src, pm=None, fred=None, fmt=None, rel=None):
    r = {"d": d.isoformat(), "t": t, "tz": tz, "cc": cc, "ev": ev, "per": per, "imp": imp, "st": st, "src": src}
    if pm:
        r["pm"] = pm
    if fred:
        r["fred"] = fred
        r["fmt"] = fmt
    if rel:
        r["rel"] = rel
    return r


def main():
    rows = []
    MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    for s in FOMC:
        rows.append(row(D.fromisoformat(s), "14:00", "NY", "US", "FOMC rate decision", "", 3, "official", SRC["fomc"]))
    for s in ECB:
        rows.append(row(D.fromisoformat(s), "14:15", "EU", "EA", "ECB rate decision", "", 3, "official", SRC["ecb"]))
    for s in BOE:
        rows.append(row(D.fromisoformat(s), "12:00", "UK", "GB", "BoE rate decision", "", 3, "official", SRC["boe"]))
    for y in (2026, 2027):
        for m in range(1, 13):
            py, pmn = month_add(y, m, -1)
            pm = f"{py:04d}-{pmn:02d}"
            per = MON[pmn - 1]
            e = empsit_date(py, pmn)
            rows.append(row(e, "08:30", "NY", "US", "Nonfarm payrolls", per, 3, "est", SRC["empsit"], pm, "PAYEMS", "chg", "NFP"))
            rows.append(row(e, "08:30", "NY", "US", "Unemployment rate", per, 3, "est", SRC["empsit"], pm, "UNRATE", "level", "NFP"))
            c = next_weekday(D(y, m, 10))
            rows.append(row(c, "08:30", "NY", "US", "CPI, year on year", per, 3, "est", SRC["cpi"], pm, "CPIAUCSL", "yoy", "CPI"))
            p = next_weekday(c + dt.timedelta(days=1))
            rows.append(row(p, "08:30", "NY", "US", "PPI", per, 2, "est", SRC["ppi"], pm, None, None, None))
            r = next_weekday(D(y, m, 15))
            rows.append(row(r, "08:30", "NY", "US", "Retail sales, month on month", per, 2, "est", SRC["retail"], pm, "RSAFS", "mom", "RETAIL"))
            pce = last_weekday(y, m, 4)
            rows.append(row(pce, "08:30", "NY", "US", "PCE price index, year on year", per, 3, "est", SRC["pce"], pm, "PCEPI", "yoy", "PCE"))
            if m in (1, 4, 7, 10):
                q = (pmn - 1) // 3 + 1
                qm = f"{py:04d}-{3 * (q - 1) + 1:02d}"
                g = last_weekday(y, m, 3)
                rows.append(row(g, "08:30", "NY", "US", "GDP, advance, annualised", f"Q{q}", 3, "est", SRC["gdp"], qm, "GDPC1", "qoq", "GDP"))
    rows.sort(key=lambda r: (r["d"], r["t"], r["ev"]))
    doc = {"_note": "Bundled schedule for ECO. st=official: date published by the institution. st=est: the usual pattern of the "
           "agency's schedule (see src); a FRED key replaces it from release dates. No actual values live here.",
           "from": "2026-01-01", "to": "2027-12-31", "rows": rows}
    OUT.write_text(json.dumps(doc, indent=1, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
    print("wrote", OUT, len(rows), "rows")


if __name__ == "__main__":
    main()
