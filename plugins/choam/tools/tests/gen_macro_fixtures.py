# Writes the synthetic macro/news/SEC fixtures in fixtures/macro (run: python gen_macro_fixtures.py fixtures/macro). Not real data.
import json, datetime, sys
from pathlib import Path
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
NOTE = "Synthetic test data in the shape of the decoded answer: not real market data."
def w(name, obj):
    if isinstance(obj, dict): obj = {"_note": NOTE, **obj}
    (out/name).write_text(json.dumps(obj, separators=(",", ":"))+"\n", newline="\n")
index = []
def reg(source, path, file): index.append({"source": source, "path": path, "file": file})

# ---- Treasury
HDR = ["Date","1 Mo","1.5 Month","2 Mo","3 Mo","4 Mo","6 Mo","1 Yr","2 Yr","3 Yr","5 Yr","7 Yr","10 Yr","20 Yr","30 Yr"]
BASE = [4.20,4.18,4.17,4.15,4.12,4.05,3.95,3.80,3.78,3.85,4.00,4.30,4.80,4.85]
def bdays(a, b):
    d = a
    while d <= b:
        if d.weekday() < 5: yield d
        d += datetime.timedelta(days=1)
def rows(a, b, drift):
    r = []
    for d in bdays(a, b):
        k = (d - datetime.date(2026,1,1)).days
        vals = [round(x + drift + 0.001*(k % 17), 3) for x in BASE]
        r.append([d.strftime("%m/%d/%Y")] + vals)
    return list(reversed(r))
w("treasury_2026.json", {"header": HDR, "rows": rows(datetime.date(2026,10,1), datetime.date(2026,11,17), 0.0)})
w("treasury_2025.json", {"header": HDR, "rows": rows(datetime.date(2025,11,1), datetime.date(2025,12,31), 0.35)})
reg("treasury-rates", "/2026/all$", "treasury_2026.json")
reg("treasury-rates", "/2025/all$", "treasury_2025.json")

# ---- ECB
yc_h = ["KEY","FREQ","REF_AREA","CURRENCY","PROVIDER_FM","INSTRUMENT_FM","PROVIDER_FM_ID","DATA_TYPE_FM","TIME_PERIOD","OBS_VALUE","OBS_STATUS"]
tenors = ["3M","6M","1Y","2Y","3Y","5Y","7Y","10Y","20Y","30Y"]
yc_rows = []
for i, t in enumerate(tenors):
    yc_rows.append(["YC.B.U2.EUR.4F.G_N_A.SV_C_YM.SR_"+t,"B","U2","EUR","4F","G_N_A","SV_C_YM","SR_"+t,"2026-11-16",round(1.9+0.1*i,4),"A"])
    yc_rows.append(["YC.B.U2.EUR.4F.G_N_A.SV_C_YM.SR_"+t,"B","U2","EUR","4F","G_N_A","SV_C_YM","SR_"+t,"2026-11-17",round(1.95+0.1*i,4),"A"])
w("ecb_yc.json", {"header": yc_h, "rows": yc_rows})
reg("ecb-data", "/service/data/YC/", "ecb_yc.json")
USD_PER_EUR = {"USD":1.0840,"JPY":165.10,"GBP":0.8412,"CHF":0.9345,"CAD":1.4980,"AUD":1.6720,"CNY":7.8105}
ex_h = ["KEY","FREQ","CURRENCY","CURRENCY_DENOM","EXR_TYPE","EXR_SUFFIX","TIME_PERIOD","OBS_VALUE","OBS_STATUS"]
ex_rows = []
for c, v in USD_PER_EUR.items():
    ex_rows.append(["EXR.D."+c+".EUR.SP00.A","D",c,"EUR","SP00","A","2026-11-16",round(v*0.998,4),"A"])
    ex_rows.append(["EXR.D."+c+".EUR.SP00.A","D",c,"EUR","SP00","A","2026-11-17",v,"A"])
w("ecb_exr.json", {"header": ex_h, "rows": ex_rows})
reg("ecb-data", "/service/data/EXR/", "ecb_exr.json")

# ---- Frankfurter
w("frankfurter_latest.json", {"amount":1.0,"base":"EUR","date":"2026-11-17","rates":USD_PER_EUR})
w("frankfurter_prev.json", {"amount":1.0,"base":"EUR","date":"2026-11-16","rates":{c: round(v*0.998,4) for c,v in USD_PER_EUR.items()}})
reg("frankfurter", "^/v1/latest$", "frankfurter_latest.json")
reg("frankfurter", "^/v1/2026%-11%-16$", "frankfurter_prev.json")

# ---- NY Fed
def ny(typ, rate, prev, extra):
    return {"refRates":[
      {"effectiveDate":"2026-11-13","type":typ,"percentRate":prev,**extra},
      {"effectiveDate":"2026-11-17","type":typ,"percentRate":rate,**extra},
      {"effectiveDate":"2026-11-16","type":typ,"percentRate":round((rate+prev)/2,2),**extra}]}
w("nyfed_sofr.json", ny("SOFR",4.05,4.02,{"percentPercentile1":3.95,"percentPercentile25":4.01,"percentPercentile75":4.08,"percentPercentile99":4.20,"volumeInBillions":2100}))
w("nyfed_effr.json", ny("EFFR",3.88,3.88,{"percentPercentile1":3.85,"percentPercentile25":3.87,"percentPercentile75":3.90,"percentPercentile99":3.95,"volumeInBillions":110,"targetRateFrom":3.75,"targetRateTo":4.00}))
w("nyfed_obfr.json", ny("OBFR",3.87,3.86,{"percentPercentile1":3.84,"percentPercentile25":3.86,"percentPercentile75":3.89,"percentPercentile99":3.94,"volumeInBillions":340}))
reg("nyfed-rates", "/secured/sofr/", "nyfed_sofr.json")
reg("nyfed-rates", "/unsecured/effr/", "nyfed_effr.json")
reg("nyfed-rates", "/unsecured/obfr/", "nyfed_obfr.json")

# ---- Fiscal Data
fd = []
for date, k in (("2026-10-31",0.0),("2026-09-30",0.05)):
    for desc, v in (("Treasury Bills",3.91),("Treasury Notes",3.40),("Treasury Bonds",3.05),("Treasury Inflation-Protected Securities (TIPS)",1.00),("Floating Rate Notes (FRN)",0.20)):
        fd.append({"record_date":date,"security_type_desc":"Marketable","security_desc":desc,"avg_interest_rate_amt":str(round(v+k,3))})
w("fiscal_bills.json", {"data":fd,"meta":{"count":len(fd)}})
reg("treasury-fiscal", "avg_interest_rates$", "fiscal_bills.json")

# ---- FRED
fh = ["observation_date","CPIAUCSL","UNRATE","PAYEMS","GDPC1","PCEPI","FEDFUNDS","RSAFS"]
fr = []
months = [(2025,m) for m in range(9,13)] + [(2026,m) for m in range(1,11)]
for i,(y,m) in enumerate(months):
    q = 22000.0 + 60*i if m in (1,4,7,10) else ""
    fr.append([f"{y}-{m:02d}-01", round(320+0.8*i,3), round(4.1+0.02*i,2), 158000+120*i, q, round(125+0.3*i,3), round(4.3-0.04*i,2), 700000+900*i])
w("fred_graph.json", {"header":fh,"rows":fr})
reg("fred-graph", "fredgraph", "fred_graph.json")
w("fred_release_dates.json", {"release_dates":[{"release_id":10,"date":"2026-12-10"},{"release_id":10,"date":"2026-11-13"},{"release_id":10,"date":"2026-10-15"}]})
reg("fred-api", "release/dates", "fred_release_dates.json")

# ---- GDELT, HN
w("gdelt_nvidia.json", {"articles":[
 {"url":"https://example.com/a1","title":"NVIDIA unveils a new accelerator","seendate":"20261117T093000Z","domain":"example.com","language":"English","sourcecountry":"United States"},
 {"url":"https://example.org/b2","title":"Chip makers rally as demand holds","seendate":"20261117T120500Z","domain":"example.org","language":"English"},
 {"url":"https://example.net/c3","title":"Analysts split on data-center spending","seendate":"20261116T201500Z","domain":"example.net","language":"English"}]})
reg("gdelt-doc", "doc", "gdelt_nvidia.json")
w("hn_nvidia.json", {"hits":[
 {"objectID":"9001","title":"NVIDIA unveils a new accelerator","url":"https://example.com/a1","created_at_i":1795001000,"points":210},
 {"objectID":"9002","title":"Show HN: tiny GPU profiler","url":None,"created_at_i":1794990000,"points":12},
 {"objectID":"9003","title":None,"story_title":"Ask HN: GPU prices","story_url":"https://example.org/gpu","created_at_i":1794980000,"points":3}]})
reg("hn-algolia", "search_by_date", "hn_nvidia.json")

# ---- RSS (decoded shape)
def item(t, link, pub, summ=""):
    return {"title":t,"linkId":0,"link":link,"published":pub,"summary":summ}
w("rss_fed.json", {"title":"Press releases","items":[
 item("Federal Reserve issues FOMC statement","https://www.federalreserve.gov/newsevents/pressreleases/monetary20261104a.htm",1794900000,"Information received since the last meeting."),
 item("Chair speaks on the economic outlook","https://www.federalreserve.gov/newsevents/speech/x.htm",1794700000)]})
w("rss_cnbc.json", {"title":"Top News","items":[
 item("Stocks rally as chip makers lead","https://www.cnbc.com/2026/11/17/stocks.html",1794998000,"Nvidia gained."),
 item("Federal Reserve issues FOMC statement!","https://www.cnbc.com/2026/11/04/fed.html",1794901000)]})
w("rss_marketwatch.json", {"title":"MarketWatch top stories","items":[
 item("Stocks rally as chip makers lead","https://www.marketwatch.com/story/stocks",1794997000),
 item("Bond yields ease after jobs data","https://www.marketwatch.com/story/bonds",1794950000),
 {"title":"An item with no time","link":"https://www.marketwatch.com/story/x","linkId":0}]})
w("rss_sec.json", {"title":"SEC press releases","items":[item("SEC charges firm in fraud case","https://www.sec.gov/news/press-release/2026-1",1794800000)]})
reg("rss-fed", "press_all", "rss_fed.json")
reg("rss-cnbc", "rss%.html", "rss_cnbc.json")
reg("rss-marketwatch", "mw_", "rss_marketwatch.json")
reg("rss-sec", "pressreleases", "rss_sec.json")

# ---- Wikipedia
w("wiki_nvidia.json", {"title":"Nvidia","description":"American technology company","extract":"Nvidia Corporation is an American technology company that designs graphics processors.","content_urls":{"desktop":{"page":"https://en.wikipedia.org/wiki/Nvidia"}}})
reg("wikipedia-summary", "summary/", "wiki_nvidia.json")

# ---- SEC
tick = {}
names = [("NVDA",1045810,"NVIDIA CORP"),("AAPL",320193,"Apple Inc."),("MSFT",789019,"MICROSOFT CORP"),("AMD",2488,"ADVANCED MICRO DEVICES INC"),
         ("NVAX",1000694,"NOVAVAX INC"),("NVO",353278,"NOVO NORDISK A S"),("BRK-B",1067983,"BERKSHIRE HATHAWAY INC"),("TSM",1046179,"TAIWAN SEMICONDUCTOR MANUFACTURING CO LTD"),
         ("ANT",2099999,"ANTHROPIC PBC")]
for i,(t,c,n) in enumerate(names): tick[str(i)] = {"cik_str":c,"ticker":t,"title":n}
w("sec_company_tickers.json", tick)
reg("sec-files", "company_tickers", "sec_company_tickers.json")
rec = {"accessionNumber":["0001045810-26-000100","0001045810-26-000080","0001045810-26-000050","0001045810-26-000010"],
 "filingDate":["2026-11-20","2026-11-01","2026-08-28","2026-02-26"],"reportDate":["2026-10-26","","2026-07-26","2026-01-25"],
 "form":["10-Q","8-K","10-Q","10-K"],"primaryDocument":["nvda-20261026.htm","nvda-8k.htm","nvda-20260726.htm","nvda-20260125.htm"],
 "primaryDocDescription":["10-Q","Current report","10-Q","10-K"],"items":["","2.02,9.01","",""]}
w("sec_submissions_nvda.json", {"cik":"1045810","name":"NVIDIA CORP","tickers":["NVDA"],"exchanges":["Nasdaq"],"sic":"3674","sicDescription":"Semiconductors & Related Devices","fiscalYearEnd":"0125","filings":{"recent":rec,"files":[]}})
reg("sec-data", "/submissions/CIK0001045810", "sec_submissions_nvda.json")

# companyconcept: revenue with restatements and a year-to-date period, plus EPS
def row(start, end, val, fy, fp, form, filed, accn):
    r = {"end":end,"val":val,"accn":accn,"fy":fy,"fp":fp,"form":form,"filed":filed}
    if start: r["start"] = start
    return r
rev = [
 row("2025-10-27","2026-01-25",39331000000,2026,"Q4","10-K","2026-02-26","0001045810-26-000010"),
 row("2025-01-27","2026-01-25",130497000000,2026,"FY","10-K","2026-02-26","0001045810-26-000010"),
 row("2026-01-26","2026-04-26",44062000000,2027,"Q1","10-Q","2026-05-28","0001045810-26-000030"),
 row("2026-01-26","2026-04-26",44100000000,2027,"Q1","10-Q/A","2026-06-10","0001045810-26-000035"),
 row("2026-04-27","2026-07-26",46743000000,2027,"Q2","10-Q","2026-08-28","0001045810-26-000050"),
 row("2026-01-26","2026-07-26",90805000000,2027,"Q2","10-Q","2026-08-28","0001045810-26-000050"),
 row("2026-07-27","2026-10-25",57000000000,2027,"Q3","10-Q","2026-11-20","0001045810-26-000100"),
]
w("sec_concept_revenues.json", {"cik":1045810,"taxonomy":"us-gaap","tag":"Revenues","label":"Revenues","entityName":"NVIDIA CORP","units":{"USD":rev}})
assets = [row(None,"2026-01-25",111601000000,2026,"FY","10-K","2026-02-26","0001045810-26-000010"),
          row(None,"2026-07-26",140000000000,2027,"Q2","10-Q","2026-08-28","0001045810-26-000050")]
w("sec_concept_assets.json", {"cik":1045810,"taxonomy":"us-gaap","tag":"Assets","label":"Assets","entityName":"NVIDIA CORP","units":{"USD":assets}})
w("sec_concept_shares.json", {"cik":1045810,"taxonomy":"dei","tag":"EntityCommonStockSharesOutstanding","label":"Entity Common Stock, Shares Outstanding","entityName":"NVIDIA CORP","units":{"shares":[row(None,"2026-11-14",24400000000,2027,"Q3","10-Q","2026-11-20","0001045810-26-000100")]}})
reg("sec-data", "/us%-gaap/Revenues%.json$", "sec_concept_revenues.json")
reg("sec-data", "/us%-gaap/Assets%.json$", "sec_concept_assets.json")
reg("sec-data", "/dei/EntityCommonStockSharesOutstanding%.json$", "sec_concept_shares.json")
(out/"index.json").write_text(json.dumps(index, indent=1)+"\n", newline="\n")
print(len(index), "entries")
