# The right to refuse: calculations for the paper

Code, plans and results for the [paper](../paper/paper_en.pdf). Reports and plans are in Russian; the tables below give the main numbers in English. "One row" here and in the reports is the secant inequality (2) of the paper.

| Folder | Section | What was tested | Main result |
|---|---|---|---|
| [`synthetic/`](synthetic/README.md) | 3, 4.1, 4.2 | order book and hydropower problems with known answers | with a strong adverse price move the right to refuse earns −129, one row +22 |
| [`lob/`](lob/REPORT.ru.md) | 4.3 | 5 cryptocurrency contracts, 48 dates, 234 contract-days | worse than one row every time; the row removes at least 98% of the loss |
| [`reserve/`](reserve/REPORT.ru.md) | 4.4 | reserve in Denmark, 2009–2022, and real weekly contracts in Germany, 2015–2018 | 3.8% of profit at last year's price, 8.7% with a surcharge for a shortfall, about zero where the supplier sets the price |
| [`forecast/`](forecast/REPORT.ru.md) | Appendix | electricity price forecast from weather, Denmark, 2026 | +8.9% of profit [3.4; 14.6] |
| [`ipo/`](ipo/REPORT.ru.md) | Appendix | 363 share offerings in India, 2021–2026 | average return 20.0%, 4.6% when weighted by the share received; the forecast added no money |
| [`funding/`](funding/REPORT.ru.md) | Appendix | funding payments of perpetual futures, 2024–2026 | the rate is predictable, but it paid no more than cash |
| [`hydro/`](hydro/README.md) | Appendix | reserve in Sweden, 2026, and convergence of SDDP | 1.05% [0.34; 1.90], not established without the last 30 days |

**How it was done.** Every plan was written before its test period was calculated. `results/plan_sha256.txt` keeps the checksums, `DEVIATIONS.ru.md` lists what changed later. The plans were not registered externally. An independent review found errors in the first versions of `reserve/` and `hydro/`; the reports say what was corrected. Some checksums of code no longer match because of these corrections and because paths changed when the files were moved here.

**Literature.** [`LITERATURE.md`](LITERATURE.md) lists the published models examined for the paper and how each of them writes the executed volume.

**Old names in the reports.** `improve/` is now `synthetic/`, `lob_refusal/` is `lob/`, `german/` is `reserve/`, `hydro_real/` is `hydro/`.

## Data

No market data are stored here. The scripts download them from open sources; please check the terms of each source.

| Folder | Source | Script |
|---|---|---|
| `lob/` | [Tardis.dev](https://tardis.dev), free first days of months | `code/fetch.sh` |
| `reserve/` | [Energi Data Service](https://www.energidataservice.dk), [regelleistung.net](https://www.regelleistung.net), [netztransparenz.de](https://www.netztransparenz.de) | `code/fetch_eds.py`, `code/scan.py`, `code/fetch_bids.py`, `code/fetch_act.py` |
| `forecast/` | Energi Data Service, [Open-Meteo](https://open-meteo.com) | `code/fetch.py` |
| `ipo/` | [Kaggle, CC0](https://www.kaggle.com/datasets/karanammithul/ipo-data-india-2010-2025) | download by hand |
| `funding/` | [Binance](https://data.binance.vision) | `code/fetch.py` |
| `hydro/` | [Svenska kraftnät](https://mimer.svk.se), [eSett](https://opendata.esett.com), [SMHI](https://opendata.smhi.se) | `code/fetch.py` |

## Checks that need no data

```bash
../code/jl.sh synthetic/test_breaks.jl
python3 -I synthetic/row_bound_check.py
python3 -I synthetic/multistage_check.py
../code/jl.sh lob/code/test_models.jl
LEAN=/path/to/lean ../lean/check.sh
```
