# CHOAM

A market-data terminal inside Worms Ultimate Mayhem, for the menus, the lobby and other players' turns. It shows
quotes, charts, news, company filings, rates, currencies and crypto from public sources, behind a command line.
Needs Melange 0.18.0 or later. Client-only: it changes nothing in the match and sends nothing to other players.

Delayed public data, for information only. Not investment advice.

## Using it

- **Ctrl+Shift+T** opens and closes the terminal (settings: Alt+T or Ctrl+Shift+Y instead). It is not an F-key
  because F8 is the EQUITY key inside the terminal. On your own turn in a match only the ticker tape shows, so your keys
  move the worm.
- Type a command and press Enter. The grammar is `[security] [key] [function] [arguments]`:
  - `NVDA US Equity GP` the price graph, also written `nvda gp` or `NVDA US <EQUITY> GP`
  - `ANT DES` the description of a company; `NVDA GP 5Y CANDLE`; `NVDA HP W`; `NVDA COMP AMD INTC 1Y`
  - `EURUSD Curncy GP`, `CL1 Comdty`, `BTC Crypto GP`, `SPX Index`, `US10Y Govt`
  - `7203 JP GP`, `VOD LN GP`, `SAP GR DES`, `700 HK GP` for other exchanges (two-letter codes)
  - bare functions: `W` (your watchlist: `W ADD NVDA`, `W DEL NVDA`), `TOP`, `WEI`, `ECO`, `FXC`, `GC`, `MMKT`, `CMDTY`,
    `CRYPTO`, `MOST`, `IMAP`, `SRC`; `HELP` lists them all, `GP HELP` shows one
  - F2 to F12 are the sector keys (GOVT, CORP, MTGE, MMKT, MUNI, PFD, EQUITY, CMDTY, INDEX, CRNCY, CRYPTO). Corporate
    bonds, mortgages, munis and preferreds have no free data source, so those keys are grey.
- Up and Down walk your command history. A mistyped function or symbol suggests the closest match.

## Sources and terms

CHOAM never opens a connection itself. Melange does the fetching, only from the sources listed in this plugin's
manifest (`network.sources`), and only after you allow each one (the first time, and under Melange's network
settings). The hosts see your IP address and the symbols asked for; no game data, Steam name or save information is
sent. With `[NetFeeds] Enabled=0` in Melange's ini nothing is fetched and the functions say so.

| Source (id) | Host | Used for | Risk | Setup |
|---|---|---|---|---|
| Yahoo Finance (`yahoo-chart`) | query1.finance.yahoo.com | stock, index, FX and futures prices, charts, MOST | high | off until you allow it |
| Twelve Data (`twelvedata`) | api.twelvedata.com | the alternative equity source | medium | your own free key |
| SEC EDGAR (`sec-data`, `sec-files`) | data.sec.gov, www.sec.gov | DES, FA, CF, PEER, RV | low | your contact address |
| US Treasury (`treasury-rates`, `treasury-fiscal`) | home.treasury.gov, api.fiscaldata.treasury.gov | yield curve, rates | low | none |
| Frankfurter, ECB (`frankfurter`, `ecb-data`) | api.frankfurter.dev, data-api.ecb.europa.eu | FX rates, euro curve | low | none |
| NY Fed (`nyfed-rates`) | markets.newyorkfed.org | SOFR, EFFR | low | none |
| FRED (`fred-graph`, `fred-api`) | fred.stlouisfed.org, api.stlouisfed.org | ECO and rates series | medium / low | the API source needs a free key |
| Coinbase, Kraken (`coinbase`, `kraken`) | api.exchange.coinbase.com, api.kraken.com | crypto prices | low | none |
| CoinGecko (`coingecko`) | api.coingecko.com | CRYPTO screen | medium | none; credit shown |
| GDELT (`gdelt-doc`) | api.gdeltproject.org | company and world news | low | none; it limits requests per IP |
| Hacker News (`hn-algolia`) | hn.algolia.com | tech news | low | none |
| Wikipedia (`wikipedia-summary`) | en.wikipedia.org | company summaries | low | none |
| Press feeds (`rss-fed`, `rss-sec`, `rss-cnbc`, `rss-marketwatch`) | federalreserve.gov, sec.gov, cnbc.com, dowjones.io | headlines | low / medium | none |

The hosts and risk levels mirror the Store's `policy/network-sources.json`. Each source's attribution and terms are
on the terminal's `SRC` screen.

### Risk notes

- **Yahoo Finance** has no official API and its terms are for personal use. The endpoint can change or stop without
  notice. That is why it is off until you turn it on; a Twelve Data key is the alternative (8 requests a minute on the
  free plan, which CHOAM paces itself to).
- **SEC EDGAR** refuses requests that do not name who is asking. Without a contact address the SEC functions show
  "SEC needs a contact address".
- **CoinGecko**, **FRED graph** and the **CNBC and MarketWatch** feeds are public but have terms that limit heavy or
  commercial use; CHOAM polls them rarely and only for panels you can see.
- Prices are delayed and may be wrong. This is not investment advice.

### Setup for keys and contact

Both are done on the terminal's `SRC` screen (type `SRC`).

- **Prices**: in the plugin's settings pick the equity price source. Yahoo needs you to allow the `yahoo-chart` source.
  For Twelve Data, copy your key, then press **Paste key** on its `SRC` row; Melange stores it, CHOAM never sees it.
- **SEC contact**: press the contact button on the SEC row; Melange opens its own window where you type a contact
  address once. It is sent only to sec.gov, as the SEC asks. Nothing is sent before you set it.
- **FRED**: the graph source needs nothing; for exact release dates in `ECO`, paste a free FRED API key the same way.

## Settings

Open key, size, the CHOAM chip, the ticker tape in matches, the equity price source, the refresh interval, sounds,
value flashes, how many panels open, and **Debug hooks** (extra log lines).

## Functions

`HELP` lists every function and `GP HELP` explains one. Price and company: `W`, `GP`, `GIP`, `GPO`, `GPC`, `HP`,
`COMP`, `DES`, `MOST`, `FA`, `CF`, `PEER`, `RV`. Markets: `WEI`, `ECO`, `FXC`, `FX`, `GC`, `CRVF`, `MMKT`, `CMDTY`,
`CRYPTO`, `IMAP`. News: `N`, `CN`, `TOP`. In a match: `HOUSE` shows each team's total health as a ticker (a game
board, not market data, and it needs no network). `SRC` shows sources, terms and consent.

## For developers

`mod/client/init.lua` is generated: edit `src/*.lua` and run `python tools/build_lua.py` (`--check` verifies).
`src/15_data.lua` is generated from `tools/data/*.json` by `python tools/gen_data.py`. Tests:
`python tools/tests/run_tests.py` (needs `lua54_cli`, set `MELANGE_LUA` or build it in a Melange checkout).
`tools/tests/mock_wum.lua` fakes `wum`, including a `wum.net` that replays fixtures. In the game,
`lua.eval @choam CHOAM.parse('NVDA US Equity GP')` returns the parsed command.
