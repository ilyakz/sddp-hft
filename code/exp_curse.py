#!/usr/bin/env python3
"""Раздел Б плана: таблица и данные рисунка по файлам curse_РЫНОК_w*.csv, которые пишет exp_curse.jl.

    python3 exp_curse.py [--dir ../results] [--out ../results] [РЫНОК ...]

Пишет curse_table.txt и curse_fig.csv. Все величины — в среднем на одно решение с пустой позицией, включая решения без
заявок (у них всё равно нулю).

Интервалы. Строки одного состояния зависимы: у них общие стакан, лента и независимое дерево. Поэтому единица наблюдения —
состояние, а не строка: погрешность кластерная, распределение Стьюдента с (число состояний - 1) степенями свободы. Рядом
повторён расчёт, где кластер — отрезок времени (RTS 10 минут, BTC 30 минут): он допускает зависимость соседних состояний.
Пул сценариев при этом считается заданным: интервалы не включают то, что другой день дал бы другой пул.

Гипотезы и правило решения. Записаны до полного расчёта и до чтения btc22, но после пробы на 30 состояниях RTS и 40
состояниях btc21. «Убывает с ростом B» значит: наклон по ln B отрицателен при одностороннем p < 0,05 и ни один шаг к
следующему B не даёт значимого роста (p < 0,05 с поправкой Холма на число шагов).
  Б1. разрыв = обещание - значение на независимом дереве: среднее по всем B больше нуля (p < 0,05), и разрыв убывает;
  Б2. доля решений с заявками убывает.
"""
import argparse
import csv
import glob
import math
import os
import re
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
# единица: пункты индекса на RTS, центы США на BTC (пункт = 1/20 доллара цены, лот = 100 долларов контракта)
MARKETS = {
    "rts": ("RTS, калибровка 1 июля 2014, 10:00–14:00", "пункты", 600),
    "btc21": ("BTCUSD, 21 октября 2020", "центы", 1800),
    "btc22": ("BTCUSD, 22 октября 2020 (проверка)", "центы", 1800),
}


def t_tail(t, nu):
    """P(T > t) у распределения Стьюдента: после замены t = sqrt(nu)·tg(a) плотность равна cos(a)^(nu-1)."""
    if t < 0:
        return 1 - t_tail(-t, nu)
    a0 = math.atan(t / math.sqrt(nu))
    # подынтегральная функция падает быстро, поэтому сетка идёт по масштабу её спада
    width = min(math.pi / 2 - a0, 40 / (math.sqrt(nu) * max(1.0, t / 4)))
    a = np.linspace(a0, a0 + width, 20001)
    log_norm = math.lgamma((nu + 1) / 2) - math.lgamma(nu / 2) - 0.5 * math.log(math.pi)
    f = np.exp(log_norm + (nu - 1) * np.log(np.maximum(np.cos(a), 1e-300)))
    return float(np.sum((f[1:] + f[:-1]) / 2) * (a[1] - a[0]))


def t_quantile(nu, p=0.025):
    lo, hi = 0.0, 100.0
    for _ in range(60):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if t_tail(mid, nu) > p else (lo, mid)
    return (lo + hi) / 2


def cluster_mean(x, cluster, den=None):
    """Среднее x (или отношение сумм x и den), кластерная погрешность, число кластеров."""
    den = np.ones(len(x)) if den is None else den
    if den.sum() == 0:
        return math.nan, math.nan, 0
    r = x.sum() / den.sum()
    _, idx = np.unique(cluster, return_inverse=True)
    e = np.bincount(idx, weights=x - r * den)
    g = len(e)
    return r, math.sqrt(g / (g - 1) * np.sum(e**2)) / den.sum(), g


class Estimate:
    def __init__(self, x, data, den=None):
        self.mean, self.se, g = cluster_mean(x, data.state, den)
        self.half = t_quantile(g - 1) * self.se if g > 1 else math.nan
        self.nu = g - 1
        _, self.se_block, gb = cluster_mean(x, data.block, den)
        self.half_block = t_quantile(gb - 1) * self.se_block if gb > 1 else math.nan
        self.nu_block = gb - 1

    def p(self, sign, block=False):
        """Односторонний p против «sign·среднее ≤ 0»; при нулевом разбросе отличие не доказано."""
        se, nu = (self.se_block, self.nu_block) if block else (self.se, self.nu)
        return t_tail(sign * self.mean / se, nu) if se > 0 else 1.0

    def __str__(self):
        return "—" if math.isnan(self.mean) else f"{self.mean:z.3f} ± {self.half:.3f}"      # z: без «-0.000»


class Data:
    """Строки одного рынка в виде массивов [состояние, B, зерно]; состояния отсортированы по времени."""

    def __init__(self, name, folder):
        rows = {}
        for path in sorted(glob.glob(os.path.join(folder, f"curse_{name}_w*.csv"))):
            if not re.fullmatch(rf"curse_{name}_w\d+\.csv", os.path.basename(path)):
                continue
            with open(path, newline="") as f:
                for r in csv.DictReader(f):
                    key = (int(r["state"]), int(r["B"]), int(r["seed"]))
                    if key in rows:
                        sys.exit(f"{path}: повтор строки {key}")
                    rows[key] = r
        self.n = len(rows)
        if self.n == 0:
            return
        states, self.B, seeds = (sorted({k[i] for k in rows}) for i in range(3))
        self.seeds = len(seeds)
        if self.n != len(states) * len(self.B) * len(seeds):
            sys.exit(f"{name}: сетка состояний, B и зёрен неполна, строк {self.n}; дождитесь конца расчёта")

        def col(c):
            return np.array([[[float(rows[s, b, r][c]) for r in seeds] for b in self.B] for s in states])

        time = col("time")[:, 0, 0]
        self.time = time
        self.state = np.arange(len(states))
        self.block = time // MARKETS[name][2]
        unit = 1.0 if name == "rts" else 1e4 / col("mid")
        q = {c: col(c) for c in ("quoted", "lots", "posted", "filled")}
        q |= {c: col(c) * unit for c in ("promise", "rounded", "indep", "indep_se", "tape")}
        q["gap"] = q["promise"] - q["indep"]
        q["gap_tape"] = q["indep"] - q["tape"]
        # Дальше нужны только средние по зёрнам: при равном числе зёрен кластерная погрешность от этого не меняется
        self.q = {c: x.mean(axis=2) for c, x in q.items()}

    def est(self, c, j):
        return Estimate(self.q[c][:, j], self)

    def slope(self, c):
        """Наклон величины по ln B: сначала в каждом состоянии, потом среднее по состояниям."""
        z = np.log(self.B) - np.mean(np.log(self.B))
        return Estimate(self.q[c] @ z / np.sum(z**2), self)


def holm(p):
    p = np.array(p)
    order = np.argsort(p)
    adj = np.empty(len(p))
    worst = 0.0
    for rank, i in enumerate(order):
        worst = max(worst, (len(p) - rank) * p[i])
        adj[i] = min(worst, 1.0)
    return adj


def pf(p):
    return "< 0,0001" if p < 1e-4 else f"{p:.4f}".replace(".", ",")


def pe(p):
    return pf(p) if p < 1e-4 else "= " + pf(p)


def table(head, rows):
    w = [max(len(str(r[i])) for r in [head, *rows]) for i in range(len(head))]
    return ["  " + "  ".join(str(x).rjust(w[i]) for i, x in enumerate(r)) for r in [head, *rows]]


def report(name, d):
    title, unit, block = MARKETS[name]
    J = range(len(d.B))
    out = [f"=== {title} ===",
           f"состояний {len(d.state)}, зёрен дерева {d.seeds}, отрезков по {block // 60} мин {len(set(d.block))}; деньги: {unit} на решение; ± — 95%", ""]
    out += ["Одно и то же решение: обещание LP, независимое дерево, лента"]
    out += table(["B", "обещание", "независимое дерево", "лента", "разрыв (Б1)", "дерево − лента"],
                 [[d.B[j], *(d.est(c, j) for c in ("promise", "indep", "tape", "gap", "gap_tape"))] for j in J])
    rounding = max(abs(np.mean(d.q["rounded"][:, j] - d.q["promise"][:, j])) for j in J)
    out += [f"  округление до целых лотов меняет обещание в среднем не больше чем на {rounding:.4f}",
            "  «0.000 ± 0.000»: каждое решение дало ноль (нет заявок, нет сделок или выход по цене входа); точности такой интервал не показывает", ""]
    out += ["Торговля"]
    out += table(["B", "доля решений с заявками (Б2)", "лотов в решении", "принято лентой", "исполнено лотов"],
                 [[d.B[j], *(d.est(c, j) for c in ("quoted", "lots", "posted", "filled"))] for j in J])
    out += ["", "В среднем на решение, в котором заявки есть"]
    per = lambda c, j: Estimate(d.q[c][:, j], d, d.q["quoted"][:, j])
    out += table(["B", "обещание", "независимое дерево", "лента"], [[d.B[j], *(per(c, j) for c in ("promise", "indep", "tape"))] for j in J])

    # Гипотезы
    steps = range(len(d.B) - 1)
    step = lambda c: [Estimate(d.q[c][:, j + 1] - d.q[c][:, j], d) for j in steps]
    gap_all, gap_slope, quoted_slope = Estimate(d.q["gap"].mean(axis=1), d), d.slope("gap"), d.slope("quoted")
    out += ["", "Разрыв при каждом B и изменения при переходе к следующему B; p односторонние, Холм внутри столбца"]
    gaps = [d.est("gap", j) for j in J]
    pg = holm([g.p(+1) for g in gaps])
    out += table(["B", "разрыв", "p: разрыв > 0"], [[d.B[j], gaps[j], pf(pg[j])] for j in J])
    dg, dq = step("gap"), step("quoted")
    cols = [holm([e.p(s) for e in x]) for x, s in ((dg, -1), (dg, +1), (dq, -1), (dq, +1))]
    out += table(["шаг B", "разрыв", "p: падает", "p: растёт", "доля с заявками", "p: падает", "p: растёт"],
                 [[f"{d.B[j]}→{d.B[j + 1]}", dg[j], pf(cols[0][j]), pf(cols[1][j]), dq[j], pf(cols[2][j]), pf(cols[3][j])] for j in steps])
    out += [""]
    verdict = {}
    for block_level in (False, True):
        how = "кластер — отрезок времени" if block_level else "кластер — состояние"
        positive = gap_all.p(+1, block_level)
        down = [x.p(-1, block_level) for x in (gap_slope, quoted_slope)]
        up = [holm([e.p(+1, block_level) for e in x]).min() for x in (dg, dq)]
        falls = [down[i] < 0.05 and up[i] >= 0.05 for i in range(2)]
        verdict[block_level] = b1, b2 = positive < 0.05 and falls[0], falls[1]
        word = {True: "принята", False: "НЕ принята"}
        out += [f"{how}:",
                f"  Б1 {word[b1]}: средний разрыв {gap_all.mean:.3f}, p {pe(positive)}; наклон по ln B {gap_slope.mean:.3f}, p {pe(down[0])}; "
                f"рост хотя бы на одном шаге: p {pe(up[0])}",
                f"  Б2 {word[b2]}: наклон доли по ln B {quoted_slope.mean:.4f}, p {pe(down[1])}; рост хотя бы на одном шаге: p {pe(up[1])}"]
    if verdict[False] != verdict[True]:
        out += ["  Выводы при двух видах кластеров РАЗНЫЕ."]
    return out + [""]


def figure_rows(name, d):
    names = {"promise": "обещание LP", "indep": "независимое дерево", "tape": "лента", "gap": "обещание минус независимое дерево",
             "quoted": "доля решений с заявками", "lots": "лотов в решении", "filled": "исполнено лотов"}
    for c, label in names.items():
        unit = {"quoted": "доля", "lots": "лоты", "filled": "лоты"}.get(c, MARKETS[name][1])
        for j, B in enumerate(d.B):
            e = d.est(c, j)
            yield [name, c, label, unit, B, *(f"{x:.6g}" for x in (e.mean, e.mean - e.half, e.mean + e.half, e.mean - e.half_block, e.mean + e.half_block)),
                   len(d.state), d.seeds]


def main():
    ap = argparse.ArgumentParser()
    default = os.path.join(HERE, "..", "results")
    ap.add_argument("--dir", default=default)
    ap.add_argument("--out", default=default)
    ap.add_argument("markets", nargs="*", metavar="РЫНОК", help=f"из {', '.join(MARKETS)}; по умолчанию все, что посчитаны")
    a = ap.parse_args()
    unknown = set(a.markets) - set(MARKETS)
    if unknown:
        sys.exit(f"неизвестный рынок: {', '.join(sorted(unknown))}")
    text, fig = [], []
    for name in a.markets or MARKETS:
        d = Data(name, a.dir)
        if d.n == 0:
            if a.markets:
                sys.exit(f"нет файлов curse_{name}_w*.csv в {a.dir}")
            continue
        text += report(name, d)
        fig += figure_rows(name, d)
    if not text:
        sys.exit(f"в {a.dir} нет файлов curse_*_w*.csv")
    print("\n".join(text))
    with open(os.path.join(a.out, "curse_table.txt"), "w") as f:
        f.write("\n".join(text) + "\n")
    with open(os.path.join(a.out, "curse_fig.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow("market quantity label unit B mean lo hi lo_block hi_block states seeds".split())
        w.writerows(fig)


if __name__ == "__main__":
    main()
