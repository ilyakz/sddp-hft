# Executing one large order

[Подробный отчёт на русском](REPORT.ru.md) · [plan written in advance, in Russian](PLAN.ru.md)

The task: buy or sell 100,000 dollars of BTCUSD on Bybit within 15 minutes, as cheaply as possible. You have to trade anyway, so no price forecast is needed. This looked like the best remaining use for the order book model.

**The answer: limit orders save almost half of the cost, but a simple rule does it better than the model.**

## Result

Five days that were not used before, the first of each month from June to October 2026. 1430 start times, a purchase and a sale at each.

| Method | Cost, basis points | 95% interval | Per 100,000 dollars |
|---|---:|---:|---:|
| **Remainder split equally over the five nearest prices** | **3.02** | 2.95–3.09 | $30 |
| Model: scenario tree with a value function | 3.15 | 3.08–3.23 | $31 |
| Whole remainder at the best price | 3.38 | 3.31–3.44 | $34 |
| Model without the value function | 4.43 | 4.38–4.48 | $44 |
| 15 equal market orders, one a minute | 5.71 | 5.70–5.72 | $57 |
| Everything at once at market | 6.75 | 6.72–6.78 | $68 |

One basis point is 0.01%. Cost is the difference between the average execution price and the middle of the book at the start, with fees.

## Four hypotheses

They were written down before any calculation on these days. The p-values have the Holm correction.

| | Difference, bp | 95% interval | p | Outcome |
|---|---:|---:|---:|---|
| Best simple rule against equal market orders | −2.69 | −2.76…−2.62 | 0.0004 | confirmed |
| Model against the whole remainder at the best price | −0.23 | −0.29…−0.16 | 0.0004 | confirmed |
| **Model against the best simple rule** | **+0.13** | +0.10…+0.17 | 0.0004 | **refuted:** the model is worse on all five days |
| Model against itself without the value function | −1.28 | −1.34…−1.22 | 0.0004 | confirmed |

The last row is the good news for SDDP. Its main idea, a function that prices the unfinished remainder, does the work here. It just does not beat a rule that fits in one sentence.

## Where the saving comes from

| Method | Fee | Price | Median time |
|---|---:|---:|---:|
| Split over five prices | 2.02 | +1.00 | 110 s |
| Model | 2.01 | +1.14 | 55 s |
| At the best price | 2.00 | +1.38 | 20 s |
| Equal market orders | 5.50 | +0.21 | 845 s |

**All of it comes from the fee:** 0.020% for a limit order against 0.055% for a market order. On price alone limit orders are worse, because they are filled when the market moves against them. This is the same adverse selection that made the trading model lose money. With equal fees, market orders would be cheaper.

The model probably loses because its value function does not know the place in the queue, so it hurries. I did not test this explanation.

## Other conditions

Costs in basis points, without hypothesis tests.

| Condition | Equal market orders | Five prices | Model | Model minus rule |
|---|---:|---:|---:|---:|
| 10,000 dollars | 5.55 | **2.90** | 2.98 | +0.09 [0.04; 0.14] |
| 30,000 dollars | 5.59 | **2.93** | 3.05 | +0.12 [0.08; 0.16] |
| 300,000 dollars | 6.03 | **3.23** | 3.41 | +0.18 [0.12; 0.25] |
| Cautious queue estimate | 5.71 | **3.03** | 3.15 | +0.13 [0.09; 0.17] |
| Delay of 1 second instead of 0.2 | 5.71 | **3.02** | 3.14 | +0.12 [0.08; 0.17] |
| 1 November and 1 December 2026 | 5.72 | **3.30** | 3.50 | +0.20 [0.08; 0.32] |

The order of the three methods is the same everywhere. The advantage of the model over a single order at the best price is not: it disappears for 10,000 dollars and on the last two days.

## What to be careful about

- **The market in this calculation does not react to the order.** This is the main limitation. The order is about 12 times larger than what usually stands at the best price, and it is 7% to 34% of the usual 15-minute volume, depending on the day. Real costs of limit orders may be higher. The rule stays cheaper than market orders until its own influence adds about 2.7 basis points.
- Prices are grouped by 5 dollars, and the place in the queue is approximate.
- Five days, all of them the first of a month, one exchange, the basic fee level.
- The simple rule was chosen on 1 May 2026 from 62 candidates, the model was tried there in 18 variants.

## Checks

- 18 tests on small records where the answer is computed by hand. They need no market data.
- A second simulator in Python recomputed 384 runs from the raw decisions. All agree to about 1e-10.
- Replacing everything after the current moment does not change past decisions: 12 out of 12.
- Checksums of the plan, the code and the data were saved before the calculation: [`results/opened.txt`](results/opened.txt).

`PLAN.ru.md` matches its checksum. In the code only file paths were changed for this repository, and `run_final.sh` now also builds the value function for 1 May, so those checksums differ. The new copy was run again and gives the same numbers.

## Run

```bash
cd execution/code
../../code/jl.sh test_exec.jl      # no market data needed
```

The full calculation needs the Tardis.dev files listed in [`data/README.md`](../data/README.md), about 10 GB of free memory and, on my laptop, about 45 minutes:

```bash
(cd ../../code && for d in 2026-11-01 2026-12-01; do ./jl.sh btc26_data.jl $d; done)
./convert.sh                       # order book records for May to October
./run_final.sh value               # value functions
./run_final.sh main                # five main days
./run_final.sh extra               # other conditions
python3 stats.py main              # tables and hypotheses
```
