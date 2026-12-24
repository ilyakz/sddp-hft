# Сводка и независимая проверка расчётов fresh.jl. Только стандартная библиотека и numpy.
#
#   python3 -I analyze_fresh.py > results/analysis.out
#
# Файлы FRED читаются заново, без кода на Julia. Покупка и удержание, равные веса, минимальная дисперсия и
# «только индекс» пересчитываются в долларах, с процентами на остаток денег, и сравниваются с путями Julia.
# Для всех стратегий, включая SDDP, доходность восстанавливается из одних только долей после сделок.

import bisect, csv, datetime as dt, math, sys
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent
FRED = HERE.parent / "data" / "fred"
PATHS = HERE / "results" / "paths"
COST, FIRST_G, WINDOW, BLOCK, DRAWS, SEED = 0.001, 53, 52, 4, 5000, 20261107
MAIN, BASE = "SDDP_l10", "EW4"
PLAN = ["BH", "EW4", "MV4", "MY_l10", "SP"]                   # сравнения из плана
LABEL = {"BH": "купить и держать", "EW4": "равные веса", "MV4": "мин. дисперсия", "MY_l10": "один шаг", "SP": "только S&P 500",
         "SDDP_l10": "SDDP", "BTC": "только биткоин"}

# ---------- Данные заново ----------

def fred(name):
    with open(FRED / f"{name}.csv") as f:
        rows = list(csv.reader(f))[1:]
    return {dt.date.fromisoformat(a): float(b) for a, b in rows if b.strip() not in ("", ".")}

sp, btc, tb = fred("SP500"), fred("CBBTCUSD"), fred("DTB3")
days = sorted(d for d in sp.keys() & btc.keys() if d >= dt.date(2016, 12, 1))
tb_days = sorted(tb)
def rate(d):
    return tb[tb_days[bisect.bisect_right(tb_days, d) - 1]] / 100
P = np.array([[sp[d], btc[d]] for d in days])
growth = np.array([(1 - rate(a) * 91 / 360) ** (-(b - a).days / 91) for a, b in zip(days, days[1:])])   # деньги от дня к дню
grid = [i for i, d in enumerate(days) if i + 1 == len(days) or d.isocalendar()[:2] != days[i + 1].isocalendar()[:2]]
money = lambda i, j: float(np.prod(growth[i:j]))
FIRST = FIRST_G - 1                                            # номер первой даты решения с нуля
K = len(grid) - 1 - FIRST

# ---------- Независимый симулятор в долларах ----------

def after_cost(hold, cash, w):
    """Позиции в долларах после сделки к долям w: богатство ищется делением пополам."""
    lo, hi = 0.0, hold.sum() + cash
    for _ in range(200):
        W = (lo + hi) / 2
        lo, hi = (W, hi) if W + COST * np.abs(w * W - hold).sum() < hold.sum() + cash else (lo, W)
    return w * (lo + hi) / 2

def simulate_usd(target, lag=1, weights=False):
    """target(k, x) — желаемые доли на k-й неделе проверки или None, если сделок нет; x — доли до сделки."""
    q, cash, last, wealth, shares = np.zeros(2), 1.0, None, [], []
    for k in range(K):
        d = grid[FIRST + k]
        e = d + lag
        if last is not None:
            cash *= money(last, d)
        w = target(k, q * P[d] / (q @ P[d] + cash))
        dq = np.zeros(2) if w is None else (after_cost(q * P[d], cash, np.asarray(w, float)) - q * P[d]) / P[d]
        cash *= money(d, e)
        sell = -np.minimum(dq, 0) @ P[e] * (1 - COST)
        buy = np.maximum(dq, 0) @ P[e] * (1 + COST)
        if buy > cash + sell:                                  # цена выросла до исполнения: покупаем на все деньги
            dq = np.where(dq > 0, dq * (cash + sell) / buy, dq)
            buy = cash + sell
        q, cash, last = q + dq, max(cash + sell - buy, 0.0), e
        wealth.append(q @ P[e] + cash)
        shares.append(q * P[e] / wealth[-1])
    end = grid[-1]
    start = money(grid[FIRST], grid[FIRST] + lag)              # один доллар дня решения к дню исполнения
    wealth = [start] + wealth[1:] + [q @ P[end] + cash * money(last, end)]   # вход, как в lowfreq, входит в первый период
    r = np.diff(wealth) / np.array(wealth[:-1])
    return (r, np.array(shares)) if weights else r

def minvar(k, _):
    if k % 4:
        return None
    rows = [grid[FIRST + k - WINDOW + j] for j in range(WINDOW + 1)]
    R = np.array([P[b] / P[a] / money(a, b) for a, b in zip(rows, rows[1:])])
    s11, s22 = R[:, 0].var(ddof=1), R[:, 1].var(ddof=1)
    s12 = ((R[:, 0] - R[:, 0].mean()) * (R[:, 1] - R[:, 1].mean())).sum() / (WINDOW - 1)
    a = min(max((s22 - s12) / (s11 + s22 - 2 * s12), 0), 1)
    return [a, 1 - a]

ONCE = lambda w: lambda k, _: w if k == 0 else None
OWN = {"BH": ONCE([.5, .5]), "SP": ONCE([1, 0]), "BTC": ONCE([0, 1]),
       "EW4": lambda k, _: [.5, .5] if k % 4 == 0 else None, "MV4": minvar}

# ---------- Пути Julia ----------

class Run:
    def __init__(self, name):
        rows = list(csv.reader(open(PATHS / f"{name}.csv")))[1:]
        G = np.array([float(r[2]) for r in list(csv.reader(open(PATHS / f"{name}.cash.csv")))[1:]])
        a = np.array([[float(v) for v in r[2:]] for r in rows])
        self.name = name
        self.start = [dt.date.fromisoformat(r[0]) for r in rows]
        self.end = [dt.date.fromisoformat(r[1]) for r in rows]
        self.r = (1 + a[:, 0]) * G - 1                          # доллары
        self.x = self.r - (G - 1)                               # сверх денег
        self.G, self.cost, self.traded, self.w = G, a[:, 1], a[:, 2], a[:, 3:]
        self.trade = np.r_[0.0, a[1:, 2]]                       # оборот без первого входа, как в lowfreq
        i = np.array([days.index(d) for d in self.start + [self.end[-1]]])
        self.asset = P[i[1:]] / P[i[:-1]] - 1                   # доходности индекса и биткоина
        self.money = np.array([money(a, b) for a, b in zip(i, i[1:])])

def replay(run):
    """Доходности из одних долей после сделок: комиссия находится из бюджета, не из файла."""
    out = []
    for k in range(len(run.r)):
        g = np.r_[1 + run.asset[k], run.money[k]]
        value = run.w[k] * g
        new = value.sum()
        if k + 1 < len(run.r):
            lo, hi, t = 0.0, new, run.w[k + 1][:2]
            for _ in range(100):
                m = (lo + hi) / 2
                lo, hi = (m, hi) if m + COST * np.abs(t * m - value[:2]).sum() < new else (lo, m)
            new = (lo + hi) / 2
        if k == 0:
            new /= 1 + COST * run.w[0][:2].sum()                # вход из денег на дате исполнения
        out.append(new - 1)
    return np.array(out)

# ---------- Показатели и бутстрап ----------

def avar(r, beta=0.10):
    s = np.sort(r, axis=-1)
    m = beta * s.shape[-1]
    k = int(m)
    return (s[..., :k].sum(-1) + (m - k) * s[..., k]) / m

def drawdown(r):
    w = np.cumprod(np.concatenate([np.ones(r.shape[:-1] + (1,)), 1 + r], -1), -1)
    return (1 - w / np.maximum.accumulate(w, -1)).max(-1)

def sharpe(x):
    s = x.std(-1, ddof=1)
    return np.where(s > 0, math.sqrt(52) * x.mean(-1) / np.where(s > 0, s, 1), 0.0)

METRIC = {
    "Доход сверх денег, %/год": (lambda s, i: 5200 * s.x[i].mean(-1)),
    "Волатильность, %/год": (lambda s, i: 100 * math.sqrt(52) * s.x[i].std(-1, ddof=1)),
    "Шарп сверх денег": (lambda s, i: sharpe(s.x[i])),
    "Наибольшая просадка, %": (lambda s, i: 100 * drawdown(s.r[i])),
    "AV@R 10%, %/нед": (lambda s, i: 100 * avar(s.r[i])),
    "Оборот, долей/год": (lambda s, i: 52 * s.trade[i].mean(-1)),
    "Комиссии, %/год": (lambda s, i: 5200 * s.cost[i].mean(-1)),
}
SH = "Шарп сверх денег"

def blocks(n, b, draws=DRAWS, seed=SEED):
    rng = np.random.default_rng(seed)
    s = rng.integers(0, n, (draws, -(-n // b), 1))
    return ((s + np.arange(b)) % n).reshape(draws, -1)[:, :n]

q95 = lambda v: np.quantile(v, [.025, .975])
cell = lambda p, v: "%.2f [%.2f; %.2f]" % (p, *q95(v))
head = lambda cols: print("| " + " | ".join(cols) + " |\n|" + "---|" * len(cols))
row = lambda cols: print("| " + " | ".join(str(c) for c in cols) + " |")

def difference(a, b, idx, metric=SH):
    f = METRIC[metric]
    every = np.arange(len(a.r))
    point = float(f(a, every) - f(b, every))
    d = f(a, idx) - f(b, idx)
    se = d.std(ddof=1)
    p = (1 + (np.abs(d - point) >= abs(point)).sum()) / (1 + len(d))       # двусторонний, распределение сдвинуто к нулю
    return point, d, se, p

def difference_hac(x, y, lags):
    """Разница Шарпа и её стандартная ошибка без бутстрапа: дельта-метод Ледуа — Вольфа, веса Бартлетта."""
    m = np.array([x.mean(), y.mean(), (x ** 2).mean(), (y ** 2).mean()])
    vx, vy = m[2] - m[0] ** 2, m[3] - m[1] ** 2
    slope = np.array([m[2] / vx ** 1.5, -m[3] / vy ** 1.5, -m[0] / 2 / vx ** 1.5, m[1] / 2 / vy ** 1.5])
    e = np.c_[x, y, x ** 2, y ** 2] - m
    S = e.T @ e / len(e)
    for l in range(1, lags + 1):
        g = e[l:].T @ e[:-l] / len(e)
        S += (1 - l / (lags + 1)) * (g + g.T)
    return float(sharpe(x) - sharpe(y)), math.sqrt(52 * slope @ S @ slope / len(e))

def holm(ps):
    order = np.argsort(ps)
    out, top = np.empty(len(ps)), 0.0
    for r, i in enumerate(order):
        top = max(top, min(1, (len(ps) - r) * ps[i]))
        out[i] = top
    return out

def main():
    have = [f.name[:-4] for f in PATHS.glob("*.csv") if f.name.count(".") == 1]
    S = {n: Run(n) for n in have}
    order = [MAIN] + PLAN
    absent = [n for n in order if n not in S]
    if absent:
        sys.exit(f"нет путей: {absent}")
    every = np.arange(K)
    idx = blocks(K, BLOCK)
    print("# S&P 500, биткоин и деньги: сводка\n")
    print(f"Общих дней {len(days)}, {days[0]} — {days[-1]}; недельных дат {len(grid)}, {days[grid[0]]} — {days[grid[-1]]}.")
    print(f"Проверка: первая дата решения {days[grid[FIRST]]}, исполнение с {S[MAIN].start[0]}, конец {S[MAIN].end[-1]}, периодов {K}.")
    assert all(len(s.r) == K for s in S.values())

    print("\n## Независимый пересчёт\n")
    head(["Стратегия", "Проверка", "Наибольшее расхождение недельной доходности"])
    worst = 0.0
    for n in sorted(S):
        if n.replace("_lag0", "") in OWN:
            own = simulate_usd(OWN[n.replace("_lag0", "")], lag=0 if n.endswith("lag0") else 1)
            e = np.abs(own - S[n].r).max()
            worst = max(worst, e)
            row([n, "полностью заново в долларах", "%.1e" % e])
        e = np.abs(replay(S[n]) - S[n].r).max()
        worst = max(worst, e, np.abs(S[n].G - S[n].money).max())
        row([n, "восстановление из долей после сделок", "%.1e" % e])
    print("\nНаибольшее расхождение из всех, включая рост денег: %.1e." % worst)

    print("\n## Главная таблица: 95% интервал блочного бутстрапа\n")
    names = order + [n for n in ("BTC",) if n in S]
    head(["Показатель"] + [LABEL[n] for n in names])
    for m, f in METRIC.items():
        row([m] + [cell(float(f(S[n], every)), f(S[n], idx)) for n in names])
    row(["Итог 1 доллара"] + ["%.2f" % np.prod(1 + S[n].r) for n in names])
    row(["Средний годовой рост, %"] + ["%.2f" % (100 * (np.prod(1 + S[n].r) ** (365.25 / (S[n].end[-1] - S[n].start[0]).days) - 1)) for n in names])
    span = (S[MAIN].end[-1] - S[MAIN].start[0]).days / 365.25
    print("\nДеньги за тот же срок: итог 1 доллара %.3f, рост %.2f%% в год." % (np.prod(S[MAIN].G), 100 * (np.prod(S[MAIN].G) ** (1 / span) - 1)))

    print("\n## Главное число\n")
    pt, d, se, p = difference(S[MAIN], S[BASE], idx)
    lo, hi = q95(d)
    print(f"Шарп SDDP − Шарп равных весов = {pt:.3f}, 95% интервал [{lo:.3f}; {hi:.3f}], стандартная ошибка {se:.3f}, p = {p:.3f} (двустороннее).")
    print(f"Наименьшая разница, заметная с вероятностью 80%: {(1.96 + 0.8416) * se:.2f}; с вероятностью 50%: {1.96 * se:.2f}.")

    print("\n## SDDP минус другая стратегия\n")
    head(["Показатель"] + [LABEL[n] for n in PLAN])
    for m in METRIC:
        row([m] + [cell(*difference(S[MAIN], S[n], idx, m)[:2]) for n in PLAN])
    res = [difference(S[MAIN], S[n], idx) for n in PLAN]
    adj = holm(np.array([r[3] for r in res]))
    row(["p для Шарпа"] + ["%.3f" % r[3] for r in res])
    row(["p с поправкой Холма на 5"] + ["%.3f" % a for a in adj])
    row(["Заметная разница Шарпа (80%)"] + ["%.2f" % ((1.96 + 0.8416) * r[2]) for r in res])

    print("\n## Длина блока: разница Шарпа SDDP и равных весов\n")
    head(["Блок, недель", "Разница и интервал", "Стандартная ошибка", "p"])
    for b in (1, 2, 4, 8, 13, 26):
        pt, d, se, p = difference(S[MAIN], S[BASE], blocks(K, b))
        row([b, cell(pt, d), "%.3f" % se, "%.3f" % p])
    print("\nБез бутстрапа, по формуле Ледуа — Вольфа с поправкой на связь соседних недель:\n")
    head(["Учтено соседних недель", "Разница и интервал", "Стандартная ошибка"])
    for lags in (0, 4, 8):
        pt, se = difference_hac(S[MAIN].x, S[BASE].x, lags)
        row([lags, "%.2f [%.2f; %.2f]" % (pt, pt - 1.96 * se, pt + 1.96 * se), "%.3f" % se])

    print("\n## По годам\n")
    print("Период относится к году даты начала.\n")
    years = np.array([d.year for d in S[MAIN].start])
    head(["Год", "Недель"] + [f"{LABEL[n]}, %" for n in order] + ["Шарп SDDP", "Шарп равных весов", "Разница без этого года",
          "Биткоин в SDDP", "Деньги в SDDP", "Недель с биткоином > 90%"])
    for y in sorted(set(years)):
        i, rest = np.flatnonzero(years == y), np.flatnonzero(years != y)
        row([y, len(i)] + ["%.1f" % (100 * (np.prod(1 + S[n].r[i]) - 1)) for n in order]
            + ["%.2f" % sharpe(S[n].x[i]) for n in (MAIN, BASE)] + ["%.2f" % (sharpe(S[MAIN].x[rest]) - sharpe(S[BASE].x[rest]))]
            + ["%.2f" % S[MAIN].w[i, 1].mean(), "%.2f" % S[MAIN].w[i, 2].mean(), int((S[MAIN].w[i, 1] > .9).sum())])

    print("\n## Доли и вклад активов\n")
    print("Вклад — средняя сумма «доля × доходность актива сверх денег» за год, до комиссий.\n")
    head(["Стратегия", "Доля S&P 500", "Доля биткоина", "Доля денег", "Вклад S&P 500, п.п./год", "Вклад биткоина, п.п./год", "Комиссии, п.п./год",
          "Сумма, п.п./год", "Недель с биткоином > 90%", "Недель с деньгами > 90%", "Недель с S&P 500 > 90%"])
    for n in names + [m for m in sorted(S) if m not in names]:
        s = S[n]
        ex = s.asset - (s.G - 1)[:, None]
        c = 5200 * (s.w[:, :2] * ex).mean(0)
        row([n] + ["%.3f" % v for v in s.w.mean(0)] + ["%.2f" % v for v in c] + ["%.2f" % (5200 * s.cost.mean()), "%.2f" % (5200 * s.x.mean())]
            + ["%d (%.0f%%)" % ((s.w[:, j] > .9).sum(), 100 * (s.w[:, j] > .9).mean()) for j in (1, 2, 0)])

    print("\n## Заявленные заранее варианты: чувствительность, не выбор\n")
    head(["Стратегия", "Доход сверх денег, %/год", "Волатильность, %", "Шарп", "Просадка, %", "Оборот", "Доля биткоина", "Доля денег", "ΔШарп к равным весам", "Расстояние долей до SDDP"])
    for n in [MAIN, "SDDP_l10_s2", "SDDP_l10_r0", "SDDP_l10_lag0", "MY_l10", "MY_l10_r0", "EW4", "EW4_lag0"]:
        if n not in S:
            continue
        s, base = S[n], S["EW4_lag0" if n.endswith("lag0") else BASE]
        v = [float(METRIC[m](s, every)) for m in list(METRIC)[:4]]
        pt, d, _, _ = difference(s, base, idx)
        row([n] + ["%.2f" % a for a in v] + ["%.2f" % METRIC["Оборот, долей/год"](s, every), "%.3f" % s.w[:, 1].mean(), "%.3f" % s.w[:, 2].mean(),
            "—" if s is base else cell(pt, d), "%.4f" % np.abs(s.w - S[MAIN].w).sum(1).mean()])

    print("\n## Разведочно: угадывает ли модель время для биткоина\n")
    w, b = S[MAIN].w[:, 1], S[MAIN].asset[:, 1] - (S[MAIN].G - 1)
    timing = lambda i: 5200 * ((w[i] * b[i]).mean(-1) - w[i].mean(-1) * b[i].mean(-1))
    print("Доходность биткоина сверх денег, %/год: взвешенная по доле SDDP {:.1f}, взвешенная по остатку 1 − доля {:.1f}, простая {:.1f}.".format(
        *(5200 * (v * b).sum() / v.sum() for v in (w, 1 - w, np.ones(K)))))
    print("Вклад биткоина минус «средняя доля × средняя доходность», п.п./год: " + cell(float(timing(every)), timing(idx)) + ".")
    one = (S[MAIN].w > .9).any(1)
    print("Недель, когда больше 90%% портфеля в чём-то одном: %d из %d (%.0f%%)." % (one.sum(), K, 100 * one.mean()))

    print("\n## Разведочно: рост со сложным процентом\n")
    print("Средняя логарифмическая доходность в долларах, %/год. В отличие от среднего арифметического она учитывает потери от колебаний.\n")
    speed = lambda s, i: 5200 * np.log1p(s.r[i]).mean(-1)
    head(["Стратегия", "Рост", "SDDP минус она"])
    row([LABEL[MAIN], "%.2f" % speed(S[MAIN], every), "—"])
    for n in PLAN:
        row([LABEL[n], "%.2f" % speed(S[n], every), cell(float(speed(S[MAIN], every) - speed(S[n], every)), speed(S[MAIN], idx) - speed(S[n], idx))])
    print("| деньги | %.2f | |" % (5200 * np.log(S[MAIN].G).mean()))

    print("\n## Разведочно: когда модель держит биткоин\n")
    past = np.array([P[grid[FIRST + k - k % 4]] / P[grid[FIRST + k - k % 4 - WINDOW]] / money(grid[FIRST + k - k % 4 - WINDOW], grid[FIRST + k - k % 4]) - 1 for k in range(K)])
    print("Рост актива сверх денег за 52 недели окна, на котором обучена модель.\n")
    head(["Больше 90% портфеля", "Недель", "Биткоин: наименьший", "медиана", "наибольший", "Индекс: медиана"])
    for name, j in (("биткоин", 1), ("деньги", 2), ("S&P 500", 0)):
        i = S[MAIN].w[:, j] > .9
        row([name, i.sum()] + ["%.0f%%" % (100 * f(past[i, 1])) for f in (np.min, np.median, np.max)] + ["%.0f%%" % (100 * np.median(past[i, 0]))])

    print("\n## Разведочно: индекс без дивидендов\n")
    print("Решения не меняются, к доходности индекса прибавлена постоянная ставка. Ставки взяты как допущение, в данных дивидендов нет.\n")
    head(["Дивиденды, %/год", "Шарп SDDP", "Шарп равных весов", "Разница и интервал"])
    for y in (0, 1, 2):
        x = {n: S[n].x + S[n].w[:, 0] * y / 5200 for n in (MAIN, BASE)}
        row([y] + ["%.3f" % sharpe(x[n]) for n in (MAIN, BASE)] + [cell(float(sharpe(x[MAIN]) - sharpe(x[BASE])), sharpe(x[MAIN][idx]) - sharpe(x[BASE][idx]))])

    jl = HERE / "results" / "main_julia.csv"
    if jl.exists():
        print("\n## Главное число функциями lowfreq (Julia, другой генератор случайных чисел)\n")
        for r in csv.DictReader(open(jl)):
            n = r["strategy"]
            own = float(sharpe(S[n].x))
            row([n, "Шарп Julia %.6f" % float(r["sharpe"]), "Python %.6f" % own, "SDDP минус она: %.4f [%.3f; %.3f]" % tuple(float(r[k]) for k in ("diff_sddp", "lo95", "hi95"))])
            assert abs(own - float(r["sharpe"])) < 1e-9

    print("\n## Время обучения SDDP\n")
    for f in sorted(PATHS.glob("*.train.csv")):
        t = [(r["kind"], float(r["seconds"])) for r in csv.DictReader(open(f))]
        for kind in ("train", "polish"):
            v = [s for k, s in t if k == kind]
            print(f"{f.name[:-10]} {kind}: {len(v)} раз, в среднем {np.mean(v):.1f} с, всего {sum(v) / 60:.1f} мин")

if __name__ == "__main__":
    main()
