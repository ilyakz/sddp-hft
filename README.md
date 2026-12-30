<div align="center">

# SDDP for limit orders

**Can stochastic dual dynamic programming earn on an order book? A 2021 thesis, finished five years later: the error, the fix, the tests and an honest answer.**

[![Watch the model trade](https://img.shields.io/badge/%E2%96%B6_Watch_it_trade-eb6834?style=for-the-badge)](https://ilyakz.github.io/sddp-hft/)
[![Paper](https://img.shields.io/badge/paper-12_pages-257de0?style=for-the-badge)](paper/paper_en.pdf)
[![Thesis](https://img.shields.io/badge/thesis-91_pages,_in_Russian-6a4ce2?style=for-the-badge)](thesis/diplom.pdf)

![Result: negative](https://img.shields.io/badge/result-negative-ec4647)
![Proofs: Lean 4](https://img.shields.io/badge/proofs-Lean_4-008a17)
![Julia](https://img.shields.io/badge/julia-1.13-9558b2)
![Python](https://img.shields.io/badge/python-3.11+-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[Русская версия](README.ru.md)

</div>

Stochastic dual dynamic programming (SDDP) is a method for planning many steps ahead under uncertainty. It runs hydropower systems, so why not use it to decide where to place limit orders? That was the question of my master's thesis in 2021.

I always wanted to finish that project. Five years later I came back to see how far the idea can really go, to look for mistakes with fresh eyes and to draw a final conclusion. One step of the original model turned out to be wrong. This repository contains the corrected model with proofs, a working program, tests on real order books and the answer.

**If you have the same idea, read this page first.** It may save you a few months.

## The short version

| Question | Answer |
|---|---|
| Can limit order execution be written as `F ≤ V`, `F ≤ x`? | **No.** The model gets the right to refuse losing trades. A real order has no such right |
| Do queue penalties or "corrected" cuts fix it? | **No.** The cuts can rise above the true cost, so the lower bound is no longer a bound |
| Is there a linear repair? | **Yes.** One extra inequality per scenario, `F ≥ V·x/X`. It is exact when demand in every losing scenario is either zero or the largest possible |
| Does this error matter on real prices? | **It depends on the terms.** On crypto order books the faulty model was worse in all 234 tests. On the reserve market it costs from nothing to 9% of profit |
| Does the correct model make money? | **No.** It lost on all three days I tested, two of them untouched before |
| Does SDDP help with a portfolio over weeks or months? | **I found no benefit** over simple rules |
| Does planning many steps ahead ever win? | **Yes, in electricity storage.** With 40 hours of storage it beat simple rules by 8.7% in every one of 14 years. With 10 hours it did not |
| Does it help to execute one large order? | **It beats market orders but loses to a simple rule.** The rule costs $30 per $100,000, the model $31, market orders $57 |

## The trap

A limit order of size `V` is executed for `min(V, x)`, where `x` is the volume that reaches it. This is not linear, so the usual trick is to write `F ≤ V` and `F ≤ x`. The trick works only when the model *wants* a larger `F`. When the price has just moved against the order, it wants `F = 0`, and the inequalities allow it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/img/costs_en_dark.svg">
  <img src="docs/img/costs_en_light.svg" alt="Exact cost of one order against the 2021 model and a corrected cut">
</picture>

The blue line is the true cost of the order, and it is not convex. The thesis already said so in 2021, which is why the model was linearized. What went unnoticed is the right to refuse: the linearized model saw the orange line. On the right the order loses on average, yet the model promises a profit.

**When it hurts.** If the price does not move against the executed order, the model mostly promises too much and still chooses reasonable orders. If it does, the decisions fall apart. Average profit on 200 synthetic problems:

| Model | No adverse price move | Strong adverse price move |
|---|---:|---:|
| `F ≤ V`, `F ≤ x`: promised | 180 | 166 |
| `F ≤ V`, `F ≤ x`: actual | 74 | **−129** |
| The same with one extra row | 75 | 22 |
| Layers at the breakpoints | 76 | 25 |

**The fix.** Add `F ≥ V·x/X`, where `X` is the largest possible demand: if half of the largest demand arrives, at least half of the order must be executed. The model can still err when demand in a losing scenario is between zero and `X`, even if the order itself is filled completely; the [paper](paper/paper_en.pdf) bounds the loss. A tighter version splits the order into layers.

**Check before you trade.** Replay the decision on the same scenarios with forced execution. On the order books below this difference matched the actual harm on average.

**The effect was known before.** Akersveen and Graabak described it in a [2018 thesis](https://nva.sikt.no/registration/0198ef891585-04a74ce3-0b5e-4414-9942-ae488f6097f2) on electricity trading, and traffic models have a similar defect called holding back. The two linear repairs are known in optimization too: the first is the secant of a concave function, the second the incremental form of piecewise linear functions. What I did not find elsewhere is when the effect spoils decisions, the bound on the loss and a measurement of the harm.

**A correction.** The [first version of the paper](paper/first-version) recommended a single layer and blamed the right to refuse for the bad decisions of the 2021 model. Neither was accurate: a single layer earns less, and most of the damage came from the penalty for breaking the queue. The version of the current paper published on 26 December 2026 said that the extra inequality errs only on partial fills. That was wrong and is corrected; the formula and the numbers did not change.

## The trap on real prices

| Market | Loss caused by the right to refuse |
|---|---|
| Five crypto contracts, 48 dates | worse than one row in all 234 tests; it promised +8.7 and got −9.0 basis points a minute |
| Reserve in Denmark, 14 years, calls paid at last year's price | 3.8% of profit [0.9; 6.8], up to 19% in one year |
| The same, market price, a shortfall is free | none |
| The same, market price, a surcharge of about €100 per missing MWh | 8.7% [4.2; 13.3] |
| Real weekly contracts in Germany, the supplier sets the price | 0.2% [−0.4; 0.8] |

One row removes almost all of the loss. On the order books it does so by almost ceasing to trade, so it makes no profit there. The Danish storage plant and its contract are hypothetical; the prices and calls are real. All calculations are in [`refusal/`](refusal/README.md).

## Does it earn?

| Data | Role | Profit of the model per 5-minute window, 95% interval | Gain of a trade: at once → after 10 s |
|---|---|---:|---:|
| RTS index future, 1 July 2014 | repeat of an earlier test | −31.7 [−50.7; −12.8] | 6.0 → −3.0 |
| BTCUSD on Bybit, 22 October 2020 | independent test | −2972 [−4358; −1587] | 8.0 → −107.0 |
| BTCUSD on Bybit, 1 December 2026 | independent test | −89.5 [−121.8; −57.1] | 1.0 → −6.2 |

Prices are in tenths of a grid step, so profits cannot be compared between rows. The BTCUSD rows have zero fees: on average the model loses about 330 dollars a day in 2020 and 21 dollars a day in 2026, before any commission.

The last column explains why. At the moment of the trade the order looks good. Ten seconds later the price has moved against it. Simple quoting strategies suffer in the same way: this is adverse selection, not a flaw of SDDP. The model handles queues, delays and costs correctly, but nothing in its scenarios forecasts the price.

## A small tree lies

This is the part I would check first in any similar project.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/img/promise_en_dark.svg">
  <img src="docs/img/promise_en_light.svg" alt="Promised and actual profit per decision against the number of scenarios per node">
</picture>

With three scenarios per node the model promises **+8.4** points per decision on RTS. The same decisions give **−13.7** on independent scenarios and **−11.2** on the actual record. The optimizer picks what happened to work in its own small sample. With 50 scenarios the promise disappears, and on RTS so does all trading. Never judge a strategy by the profit its own optimizer reports.

## Portfolios

SDDP makes more sense when decisions are linked over time, so I also tried weeks and months:

| Test | Result |
|---|---|
| 8 US stocks, weekly, 2017–2018 | Sharpe ratio above equal weights by 0.18 [−1.22; 1.32]: nothing shown |
| S&P 500 and bitcoin, weekly, 2018–2026 | below equal weights by 0.31 [−0.21; 0.86]: nothing shown |
| The same with a trend forecast (exploratory) | the forecast did not help |
| Ten-year goal with regular withdrawals, 171 start dates since 1974 | planning 40 quarters ahead beats "pick the best constant share each quarter" by 0.002 of the capital. My threshold, written down in advance, was 0.01 |

For the simple portfolio problem there is a reason: without costs, with independent periods and a homogeneous goal, the multi-step problem reduces exactly to a one-step problem. The proof is in chapter 7 of the thesis. Details are in [`portfolio/`](portfolio/README.md).

## Executing one large order

Here you have to trade anyway, so no forecast is needed. The task was to buy or sell 100,000 dollars of BTCUSD on Bybit within 15 minutes. The hypotheses were written in advance and tested on five days not used before.

| Method | Cost per 100,000 dollars |
|---|---:|
| **Remainder split equally over the five nearest prices** | **$30** |
| The model with a value function | $31 |
| Whole remainder at the best price | $34 |
| The model without a value function | $44 |
| Equal market orders, one a minute | $57 |

- **The simple rule wins.** The model is worse on all five days. The gap is small, 0.13 basis points [0.10; 0.17], but it is not chance.
- **The main idea of SDDP works.** A function that prices the unfinished remainder cuts the model's cost from 44 to 31 dollars.
- **All of the saving is the fee:** 0.020% for limit orders against 0.055% for market orders.

The market in this calculation does not react to the order, so real costs of limit orders may be higher. Details are in [`execution/`](execution/README.md).

## What this does not prove

- **Not that profit is impossible.** It shows that this model with these scenarios loses. A good forecast for the next few seconds would change the picture.
- **Three days are few.** The intervals describe the spread within a day, not between days.
- **A simulator is not an exchange.** The market does not react to my orders and there is no network delay. Both help the strategy, so reality would probably be worse.
- **The error bound does not cover real data in full.** Real market orders have limit prices, and the theorem does not.

Two things I have not tried: a value function that knows the place in the queue, and small real orders, which would show how the market reacts.

## How it was checked

- **Two simulators.** The execution simulator was written twice, in Julia and in Python, with different data structures. The comparison exposed a serious bug in the first one. After the fix, 4608 runs out of 4608 agree trade by trade.
- **Lean 4.** Five statements of the thesis and part of the paper are formally verified, some of them on the worked example or in a special case. [`lean/README.md`](lean/README.md) says exactly what is covered and what is not.
- **Plans written in advance.** Hypotheses for the two BTCUSD days were recorded before any profit was computed on them. The plan, its later deviations and its checksums are in the repository, in Russian. The [execution test](execution/PLAN.ru.md) and every test in [`refusal/`](refusal/README.md) have their own plans.
- **Independent review.** The paper was checked by a separate AI reviewer that wrote its own programs. It found real errors, they were corrected, and the reports say which.
- **Three ways to solve.** Small problems were solved by hand, as one linear program and by [SDDP.jl](https://github.com/odow/SDDP.jl).

## Run it yourself

These checks need no market data:

```bash
cd code
./jl.sh -e 'using Pkg; Pkg.instantiate()'       # once
./run_tests.sh engine theory
LEAN=/path/to/lean ../lean/check.sh              # needs Lean 4.37.1
./jl.sh exp_example.jl one                      # the synthetic example
./jl.sh ../execution/code/test_exec.jl          # execution of a large order
./jl.sh ../refusal/synthetic/test_breaks.jl     # layers at the breakpoints
```

The scripts use `systemd-run` to cap memory, so they expect Linux with systemd. Exchange records and prices are not included because I have no right to redistribute them. [`data/README.md`](data/README.md) lists what is needed and where it comes from. With the data in place, `./run_tests.sh` runs all 13 checks.

![The order book replay](docs/img/demo.png)

*The replay shows the model trading second by second. [Open it in the browser](https://ilyakz.github.io/sddp-hft/): six five-minute windows, in English and Russian.*

## What is where

| Folder | Contents |
|---|---|
| [`paper/`](paper) | the paper about the right to refuse, in English and Russian; [`first-version/`](paper/first-version) keeps the earlier one |
| [`refusal/`](refusal/README.md) | all calculations for the paper: synthetic problems, order books, reserve markets, forecasts, share offerings |
| [`thesis/`](thesis) | the corrected and extended thesis, in Russian |
| [`code/`](code) | the order book, the scenario tree, the linear model, the simulator and the experiments |
| [`lean/`](lean) | formal proofs |
| [`docs/`](docs), [`demo/`](demo) | the replay page and the scripts that build it |
| [`results/`](results) | summaries of all calculations and test logs |
| [`execution/`](execution/README.md) | execution of one large order: plan, code and results |
| [`lowfreq/`](lowfreq), [`lowfreq2026/`](lowfreq2026), [`trend2026/`](trend2026), [`portfolio/`](portfolio) | tests over weeks and months |

Comments in the code and most reports are in Russian.

## Feedback

Found a mistake, tried a similar idea or have a question? [Open an issue](https://github.com/ilyakz/sddp-hft/issues) or write to [iljakz@gmail.com](mailto:iljakz@gmail.com), in English or Russian. Corrections are especially welcome.

## Credits

This work grew out of research on high-frequency trading by Prof. D. Yu. Golembiovsky and V. S. Nimak. The original thesis was written in 2021 at Lomonosov Moscow State University under Prof. Golembiovsky, and its order book model with queues is still the foundation of this version. I am grateful for that start. They have not reviewed the new version, and all remaining errors are mine.

The program relies on [SDDP.jl](https://github.com/odow/SDDP.jl), [JuMP](https://jump.dev) and [HiGHS](https://highs.dev).

Thanks to [Anthropic](https://www.anthropic.com) and [Claude Code](https://claude.com/claude-code) with the Claude Opus 5.6 model, which helped me finish this old project: find the error, build the program, check the proofs and reach these conclusions.

**This is research, not investment advice and not a trading bot.** The code is under the [MIT license](LICENSE); the paper and the thesis are under [CC BY 4.0](TEXTS-CC-BY.md). To cite, use [`CITATION.cff`](CITATION.cff).
