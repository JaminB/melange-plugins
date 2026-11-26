# tools/data

Inputs for `tools/gen_data.py`, which writes `src/15_data.lua`. Run `python tools/gen_data.py` after editing; `--check` fails when the generated file is stale.

- `universe.json`, `peers.json`: tickers, names and peer sets. No prices.
- `anthropic.json`: the ANT company page (IPO card, funding rounds, model releases, filings).

## Fact rule for anthropic.json

Every item carries `src` (a URL, or two URLs separated by ` ; `) and `checkedAt`. `gen_data.py` refuses an item without them. A number needs a primary source (an SEC filing or anthropic.com) or two independent news sources. If it cannot be checked it is left out. No investment commentary. Update the file in each CHOAM release.

Checked on 2026-11-26:

- Company: CIK 0002130357 (Anthropic, PBC) read from the EDGAR filing index of the 424B4, accession 0001628280-26-074944, filed 2026-11-19. NVDA's CIK 0001045810 was checked against data.sec.gov companyconcept (entity NVIDIA CORP, cik 1045810) on 2026-11-26.
- IPO price, shares, option, closing and private placement: anthropic.com/news (prices-initial-public-offering, 2026-11-18; ipo-close, 2026-11-20).
- First-day open $111.50 and close $97.17: two news sources each (listed in the item).
- Rounds: the three anthropic.com announcements (2025-03-03, 2025-09-02, 2026-02-12), values as stated there (post-money, USD billions).
- Models: dates are the publication dates shown on the anthropic.com/news page itself.

Left out on purpose: lock-up expiry dates (one secondary source only; the 424B4 is over 10 MB and was not read in full), the first-day high, and any market cap before the IPO other than the rounds above. The market cap after the IPO is the live quote's, not bundled.

## Recheck of 5 src links (2026-11-26)

| src | result |
|---|---|
| anthropic.com/news/ipo-close | page read, 1,127,000,000 shares, $83.00, placement of 313,253,007 Class N matches |
| anthropic.com/news/claude-opus-5-5 | "Introducing Claude Opus 5.5", 2026-09-22 matches |
| anthropic.com/news/claude-haiku-5-5 | "Introducing Claude Haiku 5.5", 2026-10-07 matches |
| anthropic.com/news/claude-fable-and-mythos-5-2 | 2026-11-09 matches |
| sec.gov 424B4 index (0001628280-26-074944) | Form 424B4, filed 2026-11-19, filer CIK 0002130357 matches |

Also read while compiling and matching: Series E, F and G pages, s1-sec, claude-3-family, claude-3-7-sonnet, claude-4, claude-sonnet-4-5, claude-opus-4-5, claude-opus-4-6, claude-sonnet-4-6, claude-opus-4-7, claude-sonnet-5-5, christopher-stubbs-joins-long-term-benefit-trust.
