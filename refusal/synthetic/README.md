# The right to refuse: synthetic tests

Code, plans and results for Sections 3, 4.1 and 4.2 of the [paper](../../paper/paper_en.pdf). No market data are needed.

| File | What it does | Results |
|---|---|---|
| `order.jl`, `stats.py` | first test of the ordering row, layers of width 50 | `results/stats.txt` |
| `adverse.jl`, `adv_stats.py` | first test with the price moving against the order | `results/adverse_stats.txt` |
| `breaks.jl`, `breaks_stats.py` | main comparison: layers at the breakpoints, 200 problems | `results/breaks_stats.txt` |
| `tight.jl`, `tight_stats.py` | one row with the largest demand as the limit, layers of width 25 | `results/tight_stats.txt` |
| `robust.jl`, `robust_stats.py` | against the 2021 algorithm, 160 problems | `results/robust_stats.txt` |
| `hydro.jl`, `hydro_stats.py`, `hydro_check.jl` | eight-stage hydropower reserve, SDDP, check against SDDP.jl | `results/hydro_stats.txt`, `results/hydro_check.txt` |
| `scale.jl` | size of the price shift in half-spreads | `results/scale.txt` |
| `test_breaks.jl` | tests of the layer formulation | `results/test_breaks.txt` |
| `quasiconvex_check.py` | when one order needs no replacement | `results/quasiconvex_check.txt` |
| `row_bound_check.py` | the guarantee for the single row, Proposition 3 | `results/row_bound_check.txt` |
| `multistage_check.py` | the harm of a multistage model, Proposition 5 | `results/multistage_check.txt` |

The plans `PLAN1`–`PLAN4` were written before the calculations and are in Russian. Their checksums are in `results/plan_sha256.txt`; the paths inside the Julia files were changed when they were moved here, so the checksums of the code no longer match.

```bash
cd refusal/synthetic
../../code/jl.sh test_breaks.jl
../../code/jl.sh breaks.jl 1 8 3001 3200      # part 1 of 8, problems 3001-3200
python3 -I breaks_stats.py
```
