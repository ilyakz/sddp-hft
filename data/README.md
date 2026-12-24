# Data / Данные

The market data are not in the repository: I have no right to redistribute them. The code expects these files here.
Биржевых данных в репозитории нет: у меня нет права их распространять. Код ищет эти файлы в этой папке.

| File / Файл | Contents / Содержание | Source / Источник |
|---|---|---|
| `ordint_01072014.txt` | RTS index future, all orders and trades, 1 July 2014 | the author's archive, not public |
| `BTCUSD_data.tar.gz` | BTCUSD on Bybit, 21 and 22 October 2020: book and trades | the author's archive |
| `tardis/BTCUSD_book_2026-11-01.csv.gz`, `…_2026-12-01…`, `tardis/BTCUSD_trades_…` | BTCUSD on Bybit, 1 November and 1 December 2026 | [Tardis.dev](https://tardis.dev): the first day of each month is free |
| `fred/SP500.csv`, `fred/CBBTCUSD.csv`, `fred/DTB3.csv` | S&P 500, bitcoin on Coinbase, 3-month Treasury bills | [FRED](https://fred.stlouisfed.org) |
| `yahoo/*.json` | SPY, EFA, EEM, IEF, TLT, LQD, TIP, VNQ, GLD, DBC: daily prices with dividends | Yahoo Finance |
| `french/10_Industry_Portfolios*_CSV.zip` | 10 US industry portfolios, daily and monthly | [Kenneth French data library](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html) |
| `prices.csv` | daily prices of 100 large US stocks, 2016–2018 | the author's earlier course project, original source not recorded |

The replay page in `docs/` contains six five-minute excerpts: the five best prices on each side, once per second.
На странице показа в `docs/` есть шесть пятиминутных отрывков: пять лучших цен каждой стороны раз в секунду.

SHA-256 of the 2026 files / контрольные суммы файлов 2026 года:

```
af5d673e02da2d7c1abc024675e1d9bb0894aa5b7bbcbea2bc903f361bf0cd4d  tardis/BTCUSD_book_2026-11-01.csv.gz
6e39180a49a4b5ce4b7268cc6465ff643a4f44ecc5655d995e086cab11a05ece  tardis/BTCUSD_book_2026-12-01.csv.gz
3854d7b4f8db9aa736c827900fee9227f4b7e826bdcfdda09d4f0fc030e19ed2  tardis/BTCUSD_trades_2026-11-01.csv.gz
23314dced435e93194ca9cd368cfd0fa8f005b571af57d76b22d278910760650  tardis/BTCUSD_trades_2026-12-01.csv.gz
2ef5bbc1a9a5e87ce4bc8271caf84f4c2be4c384916faf60fc1d44156d03a1af  fred/CBBTCUSD.csv
f7152541c16f76ff208c74ab162e93c6492c698dba2582a4aa54433df23b2fb5  fred/DTB3.csv
bf73913b5dd34f084b86c4430410dca0f066621c5d7ac3f2ddbd3d309bb9f16c  fred/SP500.csv
```
