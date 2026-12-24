# Раздел Е плана: прогноз тренда внутри SDDP. Разведочный расчёт: данные уже просмотрены.
#
#   python3 -I trend.py > results/trend.out          около 3 минут
#
# «Тренд» считается здесь. «SDDP с трендом» берётся из results/paths (trend.jl) и проверяется
# динамическим программированием на сетке долей: та же задача без SDDP и LP, как в lowfreq2026/check_grid.py.

import sys
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "lowfreq2026"), str(HERE)]
import analyze_fresh as a
import check_grid as cg
import stage_a

F, VOL, RULES = stage_a.signals()
ON = F > 0
TREND = 0.5 * np.clip(F / 10, 0, 2) / 2 * np.minimum(0.20 / VOL, 1)

class Path_:
    """Путь стратегии, посчитанный симулятором в долларах; поля как у a.Run."""
    def __init__(self, name, target):
        self.name = name
        self.r, w = a.simulate_usd(target, weights=True)
        base = a.Run("EW4")
        self.G, self.x = base.G, self.r - (base.G - 1)
        self.w = np.c_[w, 1 - w.sum(1)]
        self.cost, self.trade = costs(self.w, base)

def costs(w, base):
    """Оборот и комиссия по долям после сделок."""
    trade = np.zeros(len(w))
    for k in range(1, len(w)):
        v = w[k - 1] * np.r_[1 + base.asset[k - 1], base.money[k - 1]]
        trade[k] = np.abs(w[k, :2] - v[:2] / v.sum()).sum()
    cost = a.COST * np.r_[trade[1:], 0.0]
    cost[0] += a.COST * w[0, :2].sum()
    return cost, trade

def grid_policy(n):
    """Решение той же задачи на сетке; у недоступного актива сценарий −50% в неделю."""
    net, plan = cg.Net(n), {}
    def target(k, x):
        if not ON[k].any():
            return np.zeros(2)
        key = (k - k % 4, *ON[k])
        if key not in plan:
            S = cg.R[a.FIRST + key[0] - a.WINDOW:a.FIRST + key[0]].copy()
            S[:, ~ON[k]] = 0.5
            plan[key] = cg.Plan(net, S)
        return plan[key].best(x)[0]
    return target

def check_ewm():
    """Рекуррентные средние против прямых сумм по определению."""
    x = np.random.default_rng(1).normal(100, 5, 400)
    worst = 0.0
    for span in (8, 35, 256):
        m, s = stage_a.ewm(x, span), stage_a.ewm(x, span, 2)
        for i in (span - 1, 300, 399):
            w = (1 - 2 / (span + 1)) ** np.arange(i, -1, -1.0)
            mean = (w * x[:i + 1]).sum() / w.sum()
            var = (w * (x[:i + 1] - mean) ** 2).sum() / (w.sum() - (w ** 2).sum() / w.sum())
            worst = max(worst, abs(m[i] - mean), abs(s[i] - var ** 0.5))
    return worst

def check_future():
    """Прогноз не меняется, если все цены после даты решения заменить шумом."""
    keep, worst = (dict(a.sp), dict(a.btc)), 0.0
    for k in (0, 100, 250, 400):
        d0, rng = a.days[a.grid[a.FIRST + k]], np.random.default_rng(k)
        for s in (a.sp, a.btc):
            for d in s:
                if d > d0:
                    s[d] *= float(np.exp(rng.normal(0, 0.5)))
        worst = max(worst, np.abs(stage_a.signals()[0][:k + 1] - F[:k + 1]).max())
        a.sp.update(keep[0]); a.btc.update(keep[1])
    return worst

def main():
    print("# Прогноз тренда внутри SDDP, раздел Е (разведочно)\n")
    print("Проверки: средние против определения %.1e; прогноз при подмене будущего %.1e" % (check_ewm(), check_future()))
    print("Недель, когда доступны оба актива, только индекс, только биткоин, ничего:",
          *[int((ON == p).all(1).sum()) for p in ([1, 1], [1, 0], [0, 1], [0, 0])], "\n")
    S = {n: a.Run(n) for n in ("SDDP_l10", "EW4", "SP", "BH")}
    S["TREND"] = Path_("TREND", lambda k, x: TREND[k])
    a.PATHS = HERE / "results" / "paths"
    S["SDDP_TREND"] = a.Run("SDDP_trend")
    a.PATHS = HERE.parent / "lowfreq2026" / "results" / "paths"
    label = {"SDDP_TREND": "SDDP с трендом", "SDDP_l10": "SDDP", "TREND": "Тренд", "EW4": "Равные веса", "SP": "Только S&P 500", "BH": "Купить и держать"}

    own = a.replay(S["SDDP_TREND"])
    print("Доходность SDDP с трендом, восстановленная из долей: наибольшее расхождение %.1e" % np.abs(own - S["SDDP_TREND"].r).max())
    bad = max((S["SDDP_TREND"].w[:, i][~ON[:, i]].max() for i in (0, 1)))
    print("Наибольшая доля недоступного актива: %.1e" % bad)
    for n in (40, 80):
        g = Path_("GRID", grid_policy(n))
        d = np.abs(g.w - S["SDDP_TREND"].w).sum(1)
        print("Сетка 1/%d: Шарп %.4f против %.4f у SDDP; расстояние долей среднее %.5f, наибольшее %.4f"
              % (n, a.sharpe(g.x), a.sharpe(S["SDDP_TREND"].x), d.mean(), d.max()))
        sys.stdout.flush()

    print()
    names = list(label)
    a.head(["Показатель"] + [label[n] for n in names])
    every = np.arange(a.K)
    for m, f in a.METRIC.items():
        a.row([m] + ["%.2f" % f(S[n], every) for n in names])
    a.row(["Доля денег"] + ["%.2f" % S[n].w[:, 2].mean() for n in names])
    print()
    idx = a.blocks(a.K, a.BLOCK)
    pairs = [("Е1", "SDDP_TREND", "SDDP_l10"), ("Е2", "SDDP_TREND", "TREND"), ("Е3", "TREND", "EW4")]
    res = [a.difference(S[x], S[y], idx) for _, x, y in pairs]
    ps = a.holm([r[3] for r in res])
    a.head(["Сравнение", "Разница Шарпа, 95% интервал", "p", "p с поправкой Холма", "Заметная разница, 80%"])
    for (h, x, y), (pt, d, se, p), q in zip(pairs, res, ps):
        a.row(["%s. %s минус %s" % (h, label[x], label[y]), a.cell(pt, d), "%.3f" % p, "%.3f" % q, "%.2f" % (2.8 * se)])
    print()
    years = sorted({d.year for d in S["EW4"].start})
    a.head(["Год"] + [label[n] + ", %" for n in names])
    for y in years:
        i = [k for k, d in enumerate(S["EW4"].start) if d.year == y]
        a.row([y] + ["%.1f" % (100 * (np.prod(1 + S[n].r[i]) - 1)) for n in names])

if __name__ == "__main__":
    main()
