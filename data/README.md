# Data / Данные

The market data are not in the repository: I have no right to redistribute them. The code expects these files here.
Биржевых данных в репозитории нет: у меня нет права их распространять. Код ищет эти файлы в этой папке.

| File / Файл | Contents / Содержание | Source / Источник |
|---|---|---|
| `ordint_01072014.txt` | RTS index future, all orders and trades, 1 July 2014 | the author's archive, not public |
| `BTCUSD_data.tar.gz` | BTCUSD on Bybit, 21 and 22 October 2020: book and trades | the author's archive |
| `tardis/BTCUSD_book_2026-MM-01.csv.gz`, `tardis/BTCUSD_trades_2026-MM-01.csv.gz` | BTCUSD on Bybit, the first day of each month from May to December 2026. November and December are enough for everything except [`execution/`](../execution/README.md) | [Tardis.dev](https://tardis.dev): the first day of each month is free |
| `fred/SP500.csv`, `fred/CBBTCUSD.csv`, `fred/DTB3.csv` | S&P 500, bitcoin on Coinbase, 3-month Treasury bills | [FRED](https://fred.stlouisfed.org) |
| `yahoo/*.json` | SPY, EFA, EEM, IEF, TLT, LQD, TIP, VNQ, GLD, DBC: daily prices with dividends | Yahoo Finance |
| `french/10_Industry_Portfolios*_CSV.zip` | 10 US industry portfolios, daily and monthly | [Kenneth French data library](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html) |
| `prices.csv` | daily prices of 100 large US stocks, 2016–2018 | the author's earlier course project, original source not recorded |

The replay page in `docs/` contains six five-minute excerpts: the five best prices on each side, once per second.
На странице показа в `docs/` есть шесть пятиминутных отрывков: пять лучших цен каждой стороны раз в секунду.

SHA-256 of the 2026 files: [`SHA256SUMS`](SHA256SUMS). The code checks the Tardis.dev files against it.
Контрольные суммы файлов 2026 года: [`SHA256SUMS`](SHA256SUMS). Файлы Tardis.dev код сверяет с ними сам.
