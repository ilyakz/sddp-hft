# The right to refuse on real data: reserve in Sweden

Code, plan and results for the Swedish test in the appendix of the [paper](../../paper/paper_en.pdf). The plan and the report are in Russian: [PLAN.ru.md](PLAN.ru.md), [REPORT.ru.md](REPORT.ru.md).

**Question.** A plant promises reserve and must deliver `min(v, x)` when called. How much does it lose if its model believes that a call can be declined?

| Loss of the right to refuse against one row, % of profit | As planned | With a longer horizon |
|---|---:|---:|
| Fixed price, storage 1–10 days | 1.05 [0.34; 1.90] | 1.13 [0.36; 2.04] |
| Fixed price, storage 30–120 days | 0.38 [0.09; 0.77] | 1.01 [0.11; 1.97] |
| Market price, all storage sizes | 0.10 [−0.13; 0.38] | 0.16 [−0.29; 0.75] |

- **Real:** volumes and prices of activated mFRR reserve, capacity payments, spot prices, river discharge.
- **Hypothetical:** the plant, its reservoir and the fixed-price contract.
- **Weak point:** almost all of the loss falls in November and December 2026. Without the last 30 days it is not established.

## Run it

The data are public but not redistributed here. The scripts download them from [Svenska kraftnät](https://mimer.svk.se), [eSett](https://opendata.esett.com) and [SMHI](https://opendata.smhi.se).

```bash
cd refusal/hydro
python3 -I code/fetch.py mimer 2025-03 2026-12
python3 -I code/fetch.py esett 2025-03 2026-12
python3 -I code/fetch.py smhi
python3 -I code/prep.py train && python3 -I code/prep.py test
../../code/jl.sh code/test_dp.jl
for a in SE1 SE2 SE3 SE4; do ../../code/jl.sh code/main_run.jl $a test; done
python3 -I code/stats.py test
```

| File | What it does |
|---|---|
| `code/dp.jl` | exact calculation on a grid for all models |
| `code/main_run.jl`, `code/stats.py` | the planned comparisons |
| `code/main_ext.jl`, `code/stats_ext.py` | the longer horizon, added after the result was seen |
| `code/sweep.jl` | other contract terms and the penalty |
| `code/sddp_real.jl`, `code/test_sddp.jl` | the same models in SDDP and a check of the cut slopes |
| `code/article_numbers.py` | the numbers of the Swedish test, output in `results/article_numbers.txt` |

`results/plan_sha256.txt` holds the checksums taken before the test. `prep.py` was changed afterwards: a review found that the river series for district SE4 was the wrong one. The report lists the changes.
