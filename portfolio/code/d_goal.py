"""Раздел Г: капитал с выплатами и целью. Многошаговое решение против простых.  python3 d_goal.py [выплата в квартал]"""
import sys
import numpy as np
from common import *

PAY = float(sys.argv[1]) if len(sys.argv) > 1 else 0.01
T, WINDOW, COST, GOAL = 40, 80, 0.001, 1.0
A = np.linspace(0, 1, 21)
W = np.r_[np.linspace(0, 2, 201), np.geomspace(2.02, 40, 120)]
U = lambda w: np.minimum(w, GOAL) + 0.1 * np.maximum(w - GOAL, 0)

def quarters():
    d, _, R = french()
    k, M = by_month(d, np.c_[R, cash(d)])
    keep = k >= 1954 * 12 + 2                                   # с марта 1954, первый полный месяц ставки
    k, M = k[keep], M[keep]
    first = int(np.argmax(k % 3 == 0))
    n = (len(k) - first) // 3
    G = np.log1p(np.c_[M[:, :10].mean(1), M[:, 10]])[first:first + 3 * n].reshape(n, 3, 2).sum(1)
    return k[first:first + 3 * n:3], np.expm1(G)

key, Q = quarters()                                             # ключ первого месяца квартала; акции и векселя
N = len(key)
excess = (1 + Q[:, 0]) / (1 + Q[:, 1]) - 1

def solve(q):
    """Решения на начало квартала q: V, политика и ценность постоянной доли для каждого числа оставшихся кварталов."""
    e, rf = excess[q - WINDOW:q], Q[q - 1, 1]
    growth = (1 + rf) * (1 + A[:, None] * e[None])              # доля × сценарий
    nxt = np.maximum(W[:, None, None] * growth[None] - PAY, 0)
    V, C = U(W), np.repeat(U(W)[:, None], len(A), 1)
    pol, con, Vs = [None], [None], [V]
    f = lambda v, x: np.interp(x, W, v)
    for _ in range(T):
        X = f(V, nxt).mean(2)
        j = X.argmax(1)
        V = X[np.arange(len(W)), j]
        C = np.stack([f(C[:, a], nxt[:, a]).mean(1) for a in range(len(A))], 1)
        pol.append(A[j]); con.append(A[C.argmax(1)]); Vs.append(V)
    m = np.sort(growth, 1)
    one = A[(0.9 * growth.mean(1) + 0.1 * m[:, :8].mean(1)).argmax()]
    return pol, con, Vs, C, one, nxt

def value_of(policy, nxt):
    """Ценность политики (доля по остатку срока и капиталу) внутри модели, старт с капитала 1."""
    V = U(W)
    for n in range(1, T + 1):
        a = np.clip(np.interp(W, W, policy(n)), 0, 1)
        lo = np.minimum((a * 20 + 1e-9).astype(int), 19)
        u = a * 20 - lo
        i = np.arange(len(W))
        V = ((1 - u) * np.interp(nxt[i, lo], W, V).mean(1) + u * np.interp(nxt[i, lo + 1], W, V).mean(1))
    return float(np.interp(1.0, W, V))

def main():
    first = WINDOW
    starts = np.arange(first, N - T + 1)
    S = {q: solve(q) for q in range(first, N)}
    names = ["многошаговая", "постоянная доля с пересмотром", "постоянная доля без пересмотра", "одношаговая", "60% акций", "100% акций"]
    model = {n: [] for n in names}
    real, share = {n: [] for n in names}, {n: [] for n in names}
    for q in starts:
        pol, con, Vs, C, one, nxt = S[q]
        fix = A[int(np.interp(np.arange(len(A)), np.arange(len(A)), [np.interp(1.0, W, C[:, a]) for a in range(len(A))]).argmax())]
        flat = lambda a: (lambda n: np.full(len(W), a))
        model["многошаговая"].append(value_of(lambda n: pol[n], nxt))
        model["постоянная доля с пересмотром"].append(value_of(lambda n: con[n], nxt))
        for n, a in (("постоянная доля без пересмотра", fix), ("одношаговая", one), ("60% акций", .6), ("100% акций", 1.0)):
            model[n].append(value_of(flat(a), nxt))
        for n in names:
            w, h, used = 1.0, 0.0, []
            for s in range(T):
                left, now = T - s, S[q + s]
                a = {"многошаговая": lambda: np.interp(w, W, now[0][left]), "постоянная доля с пересмотром": lambda: np.interp(w, W, now[1][left]),
                     "постоянная доля без пересмотра": lambda: fix, "одношаговая": lambda: now[4], "60% акций": lambda: .6, "100% акций": lambda: 1.0}[n]()
                w -= COST * abs(a * w - h)
                h, b = a * w * (1 + Q[q + s, 0]), (1 - a) * w * (1 + Q[q + s, 1])
                w = max(h + b - PAY, 0.0)
                h = h if w > 0 else 0.0
                used.append(a)
            real[n].append(w); share[n].append(np.mean(used))
    qn = lambda k: f"{k // 12}, квартал {k % 12 // 3 + 1}"
    print(f"\n## Выплата {400 * PAY:.0f}% в год\n\nНачала отрезков: {qn(key[starts[0]])} — {qn(key[starts[-1]])}, всего {len(starts)}; кварталов данных {N}.\n")
    head(["Правило", "Ценность внутри модели", "Полезность на истории", "Недостача в среднем", "Отрезков с недостачей, %", "Худший итог", "Средний итог", "Средняя доля акций"])
    for n in names:
        w = np.array(real[n])
        row([n, "%.4f" % np.mean(model[n]), "%.4f" % U(w).mean(), "%.4f" % np.maximum(GOAL - w, 0).mean(), "%.0f" % (100 * (w < GOAL).mean()),
             "%.2f" % w.min(), "%.2f" % w.mean(), "%.2f" % np.mean(share[n])])
    idx = blocks(len(starts), 40)
    print()
    head(["Многошаговая минус", "Внутри модели: среднее, наибольшее", "На истории, 95% интервал", "p"])
    for n in names[1:]:
        g = np.array(model["многошаговая"]) - np.array(model[n])
        x = U(np.array(real["многошаговая"])) - U(np.array(real[n]))
        pt, lo, hi, p, _ = compare(lambda k: x[k].mean(-1), idx)
        row([n, f"{g.mean():.4f}, {g.max():.4f}", f"{pt:.4f} [{lo:.4f}; {hi:.4f}]", "%.3f" % p])
    np.savez(ROOT / "results" / f"d_goal_{PAY:g}.npz", key=key, value=np.array([np.interp(1.0, W, S[q][2][T]) for q in starts]), starts=starts, Q=Q)

main()
