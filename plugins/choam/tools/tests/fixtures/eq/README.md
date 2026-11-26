# Equity, crypto and screener fixtures

Recorded 2026-11-26 from the public endpoints the plugin's sources name, by a developer's one-off requests (the plugin
itself never does network I/O). Trimmed to a few bars; the shapes are untouched.

| File | Source | Notes |
|---|---|---|
| yahoo_spark_14.json | yahoo-chart `/v8/finance/spark?symbols=...&range=1d&interval=15m` | the 14 default watch symbols in one answer |
| yahoo_chart_ant_1mo.json | `/v8/finance/chart/ANT?range=1mo&interval=1d` | ANT's whole history: five daily bars from 2026-11-19 |
| yahoo_chart_nvda_nulls.json | `/v8/finance/chart/NVDA?range=1d&interval=5m` | first 14 bars; bars 4, 8 and 14 have every field set to null by hand (Yahoo sends null for bars without trades) |
| yahoo_screener_most_actives.json | `/v1/finance/screener/predefined/saved?scrIds=most_actives` | 5 quotes, fields the plugin reads only |
| coinbase_*.json | coinbase `ticker`, `stats`, `candles` (BTC-USD, ETH-USD) | candles: first 24 of 300 (newest first) |
| kraken_*.json | kraken `Ticker`, `OHLC` (XBTUSD) | OHLC: first 24 rows |
| twelvedata_*.json | twelvedata | SYNTHETIC: a key is needed to record these, and the plugin never holds a key; shapes follow Twelve Data's documentation |

Note: Yahoo's `range=max&interval=1d` answered with 5-minute bars for ANT (a listing that young); the chart code keeps
`meta.dataGranularity` in the series.
