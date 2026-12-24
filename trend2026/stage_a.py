# Прогноз тренда Stage A (правило из отдельного проекта автора, параметры не менялись), раздел Е плана.
#
#   python3 -I stage_a.py           пишет results/signal.csv
#
# F = clip(1,3·(0,8·среднее четырёх EWMAC + 0,2·MA200), ±20). Используются цены до даты решения включительно.
# Биткоин считается по всем календарным дням, индекс по торговым. Формулы ewm как в pandas (adjust=True, bias=False).

import sys
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "lowfreq2026"))
import analyze_fresh as a

PAIRS = {(8, 32): 5.3, (16, 64): 3.75, (32, 128): 2.65, (64, 256): 1.87}
NAN = float("nan")

def ewm(x, span, power=1):
    """Взвешенное среднее, а при power=2 несмещённое стандартное отклонение; до span наблюдений — NaN."""
    q, out = 1 - 2 / (span + 1), np.full(len(x), NAN)
    w = w2 = m = s = 0.0
    n = 0
    for i, v in enumerate(x):
        if not np.isnan(v):
            w, w2, m, s = q * w + 1, q * q * w2 + 1, q * m + v, q * s + v * v
            n += 1
        if n >= span:
            mean = m / w
            var = max(s / w - mean ** 2, 0.0)
            out[i] = mean if power == 1 else (var * w * w / (w * w - w2)) ** 0.5
    return out

def blend(s, long_run=3650):
    out, good = np.full(len(s), NAN), ~np.isnan(s)
    for i in np.flatnonzero(good):
        lo = max(0, i - long_run + 1)
        out[i] = 0.7 * s[i] + 0.3 * s[lo:i + 1][good[lo:i + 1]].mean()
    return out

def stage_a(price, per_year):
    p = np.asarray(price, float)
    sigma_p = blend(ewm(np.r_[NAN, np.diff(p)], 35, 2))
    parts, weights = [], []
    for (fast, slow), k in PAIRS.items():
        parts.append(np.clip(k * (ewm(p, fast) - ewm(p, slow)) / sigma_p, -20, 20))
        weights.append(0.2)
    sma = np.array([p[i - 199:i + 1].mean() if i >= 199 else NAN for i in range(len(p))])
    parts.append(np.where(np.isnan(sma), NAN, np.where(p > sma, 10.0, -10.0)))
    weights.append(0.2)
    f, w = np.array(parts), np.array(weights)[:, None]
    on = ~np.isnan(f)
    with np.errstate(invalid="ignore", divide="ignore"):
        F = np.clip(1.3 * np.where(on, f, 0).__mul__(w).sum(0) / (on * w).sum(0), -20, 20)
    vol = blend(ewm(np.r_[NAN, p[1:] / p[:-1] - 1], 35, 2)) * per_year ** 0.5
    return F, vol, on.sum(0)

def signals():
    """Для каждой даты решения: F, годовая волатильность и число прогретых правил у индекса и биткоина."""
    out = []
    for name, per_year in (("sp", 252), ("btc", 365)):
        series = getattr(a, name)
        d = sorted(series)
        F, vol, n = stage_a([series[x] for x in d], per_year)
        at = {x: i for i, x in enumerate(d)}
        i = [at[a.days[a.grid[a.FIRST + k]]] for k in range(a.K)]
        out.append((F[i], vol[i], n[i]))
    return [np.column_stack(c) for c in zip(*out)]

if __name__ == "__main__":
    F, vol, n = signals()
    with open(HERE / "results" / "signal.csv", "w") as f:
        f.write("date,F_sp,F_btc,vol_sp,vol_btc,rules_sp,rules_btc\n")
        for k in range(a.K):
            f.write("%s,%.12g,%.12g,%.12g,%.12g,%d,%d\n" % (a.days[a.grid[a.FIRST + k]], *F[k], *vol[k], *n[k]))
    print("недель", a.K, "; прогрето правил в первую неделю:", *n[0], "; недель до полного прогрева индекса:", int((n[:, 0] < 5).sum()))
