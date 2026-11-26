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

## What it contacts

CHOAM never opens a connection itself. Melange does the fetching, only from the sources this plugin lists in its
manifest (`network.sources`), and only with your consent the first time. The hosts see your IP address and the
symbols asked for; no game data, Steam name or save information is sent.

- Prices: Yahoo Finance (an unofficial endpoint, high risk, **off until you enable it**) or Twelve Data with your own
  free key
- Crypto: Coinbase (public prices), Kraken (fallback), CoinGecko (attributed)
- Company data: SEC EDGAR (needs a contact address you type in once; it goes only to sec.gov), Wikipedia summaries
- Rates and currencies: US Treasury, NY Fed, ECB, Frankfurter, FRED
- News: GDELT, Hacker News (Algolia), Federal Reserve, SEC, CNBC and MarketWatch headlines

Each source's attribution and terms are listed in the terminal's `SRC` screen.

## Settings

Open key, size, the CHOAM chip, the ticker tape in matches, the equity price source, the refresh interval, sounds,
value flashes, how many panels open, and **Debug hooks** (extra log lines).

## Status

This is the scaffold: the manifest, the build, the settings, the command parser with symbol mapping, autocomplete and
history, New York time (with daylight saving and market hours), number and date formats, and the bundled security
universe. The panels, charts and data functions arrive in the next steps.

## For developers

`mod/client/init.lua` is generated: edit `src/*.lua` and run `python tools/build_lua.py` (`--check` verifies).
`src/15_data.lua` is generated from `tools/data/*.json` by `python tools/gen_data.py`. Tests:
`python tools/tests/run_tests.py` (needs `lua54_cli`, set `MELANGE_LUA` or build it in a Melange checkout).
`tools/tests/mock_wum.lua` fakes `wum`, including a `wum.net` that replays fixtures. In the game,
`lua.eval @choam CHOAM.parse('NVDA US Equity GP')` returns the parsed command.
