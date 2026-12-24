"""Раздел В: стандартные правила для портфеля, без SDDP.  python3 c_portfolio.py > ../results/c_portfolio.md"""
import datetime as dt
import numpy as np
from common import *

COST = 0.001

def month_ends(d):
    return [k for k in range(len(d) - 1) if d[k].month != d[k + 1].month]

def simulate(target, d, R, rf, first):
    """target: день решения → доли; сделка на закрытии следующего дня; остаток в деньгах. Доходности с дня first."""
    n, hold, cash_, out, trade = R.shape[1], None, 1.0, np.zeros(len(d)), np.zeros(len(d))
    hold = np.zeros(n)
    for t in range(first, len(d)):
        w0 = hold.sum() + cash_
        hold, cash_ = hold * (1 + R[t]), cash_ * (1 + rf[t])
        w = target.get(t - 1)
        if w is not None:
            W = hold.sum() + cash_
            for _ in range(4):                                  # богатство после издержек
                fee = COST * np.abs(w * W - hold).sum()
                W = hold.sum() + cash_ - fee
            trade[t] = np.abs(w * W - hold).sum() / W
            hold, cash_ = w * W, W - (w * W).sum()
        out[t] = (hold.sum() + cash_) / w0 - 1
    return out, trade

def standard(d, P, ends):
    """Доли по правилам для каждого решения; только прошлые цены."""
    R = P[1:] / P[:-1] - 1
    n, out = P.shape[1], {k: {} for k in ("равные доли", "равные доли с трендом", "обратная волатильность", "обратная волатильность с трендом")}
    for q, t in enumerate(ends):
        if q < 12:
            continue
        iv = 1 / R[max(0, t - 252):t].std(0, ddof=1)
        iv /= iv.sum()
        up = P[t] > P[ends[q - 9:q + 1]].mean(0)
        eq = np.full(n, 1 / n)
        for name, w in (("равные доли", eq), ("обратная волатильность", iv)):
            out[name][t], out[name + " с трендом"][t] = w, w * up
    return out

def report(title, d, S, T, rf, first, main, idx=None):
    print(f"\n## {title}: {d[first]} — {d[-1]}\n")
    head(["Правило", "Рост в год, %", "Доход сверх денег, %/год", "Волатильность, %", "Шарп", "Наибольшая просадка, %", "Худший год, %", "Оборот, долей в год"])
    days = d[first:]
    k, F = by_month(days, rf[first:])
    M = {}
    yrs = (d[-1] - d[first]).days / 365.25
    for n, x in S.items():
        _, m = by_month(days, x[first:])
        M[n] = m
        y = np.array([np.prod(1 + m[k // 12 == a]) - 1 for a in np.unique(k // 12)])
        row([n, "%.2f" % (100 * (np.prod(1 + m) ** (1 / yrs) - 1)), "%.2f" % (1200 * (m - F).mean()), "%.1f" % (100 * 12 ** .5 * m.std(ddof=1)),
             "%.2f" % sharpe(m - F), "%.0f" % (100 * drawdown(x[first:])), "%.0f" % (100 * y.min()), "%.1f" % (T[n][first:].sum() / yrs)])
    a, b = main
    idx = blocks(len(k), 12)
    pt, lo, hi, p, se = compare(lambda q: sharpe((M[a] - F)[q]) - sharpe((M[b] - F)[q]), idx)
    g = compare(lambda q: 1200 * (np.log1p(M[a][q]) - np.log1p(M[b][q])).mean(-1), idx)
    dd = lambda x: np.array([drawdown(z) for z in x])
    D = 100 * (dd(M[a][idx[:2000]]) - dd(M[b][idx[:2000]]))
    print(f"\n«{a}» минус «{b}»: Шарп {pt:.2f} [{lo:.2f}; {hi:.2f}], p = {p:.3f}, заметная разница {2.8 * se:.2f}; рост {g[0]:.2f} [{g[1]:.2f}; {g[2]:.2f}] % в год; "
          f"просадка по месяцам {100 * (drawdown(M[a]) - drawdown(M[b])):.0f} п.п. [{np.quantile(D, .025):.0f}; {np.quantile(D, .975):.0f}].")
    return k, M, F

def funds():
    T = ["SPY", "EFA", "EEM", "IEF", "TLT", "LQD", "TIP", "VNQ", "GLD", "DBC"]
    raw = {t: dict(zip(*yahoo(t))) for t in T}
    d = sorted(set.intersection(*(set(v) for v in raw.values())))
    return T, d, np.array([[raw[t][x] for t in T] for x in d])

def main():
    print("# В. Портфель без SDDP\n\nРешение в последний торговый день месяца, сделка на следующем закрытии, издержки 0,1%.")
    T, d, P = funds()
    R, rf, ends = np.r_[np.zeros((1, len(T))), P[1:] / P[:-1] - 1], cash(d), month_ends(d)
    tg = standard(d, P, ends)
    first = ends[12] + 2                                        # день после первой сделки
    one = lambda **w: {ends[q]: np.array([w.get(t, 0.0) for t in T]) for q in range(12, len(ends))}
    tg["60% SPY и 40% IEF"], tg["только SPY"] = one(SPY=.6, IEF=.4), one(SPY=1.0)
    S, U = {}, {}
    for n, w in tg.items():
        S[n], U[n] = simulate(w, d, R, rf, ends[12] + 1)
    k, M, F = report("Десять фондов", d, S, U, rf, first, ("обратная волатильность с трендом", "60% SPY и 40% IEF"))

    print("\n### По отрезкам: Шарп (разведочно)\n")
    names = list(M)
    head(["Годы"] + names)
    for a, b in ((2007, 2011), (2012, 2016), (2017, 2021), (2022, 2026)):
        q = (k // 12 >= a) & (k // 12 <= b)
        row([f"{a}–{b}"] + ["%.2f" % sharpe((M[n] - F)[q]) for n in names])

    raw = dict(zip(*yahoo("BTC-USD")))
    b = np.array([raw.get(x, np.nan) for x in d])
    Pb = np.c_[P, b]
    Rb = np.nan_to_num(np.r_[np.zeros((1, len(T) + 1)), Pb[1:] / Pb[:-1] - 1])
    S2, U2 = {}, {}
    for n, w in tg.items():
        if n == "только SPY":
            continue
        z = {}
        for t, x in w.items():
            q = ends.index(t)
            ok = q >= 12 and not np.isnan(b[ends[q - 12]])
            on = ok and ("тренд" not in n or b[t] > b[ends[q - 9:q + 1]].mean())
            z[t] = np.r_[x * (.95 if ok else 1), .05 if on else 0.0]
        S2[n], U2[n] = simulate(z, d, Rb, rf, ends[12] + 1)
    report("Десять фондов и не больше 5% в биткоине (разведочно: биткоин выбран задним числом)", d, S2, U2, rf, first,
           ("обратная волатильность с трендом", "60% SPY и 40% IEF"))

    d, names, R = french()
    P = np.cumprod(1 + R, 0)
    s = next(k for k, x in enumerate(d) if x >= dt.date(1952, 12, 31))
    d, R, P = d[s:], R[s:], P[s:]
    rf, ends = cash(d), month_ends(d)
    tg = standard(d, P, ends)
    go = next(e for e in ends if d[e] >= dt.date(1954, 1, 25))
    S, U = {}, {}
    for n, w in tg.items():
        S[n], U[n] = simulate({t: x for t, x in w.items() if t >= go}, d, R, rf, go + 1)
    report("Десять отраслей США", d, S, U, rf, go + 2, ("обратная волатильность с трендом", "равные доли"))

if __name__ == "__main__":
    main()
