# Независимая проверка решений SDDP: та же задача на 12 недель решена динамическим программированием на сетке долей.
# Ни SDDP.jl, ни LP, ни файлов с решениями здесь нет: из analyze_fresh.py берутся только цены и симулятор в долларах.
#
#   python3 -I check_grid.py > results/check_grid.out        около 2 минут
#
# Задача однородна по богатству и при комиссии, поэтому состояние — доли индекса и биткоина.
# Ценность между узлами сетки берётся линейно; она вогнута, значит, ответ сетки — оценка снизу, а граница SDDP — сверху.

import sys
from pathlib import Path
import numpy as np
sys.path.insert(0, str(Path(__file__).resolve().parent))
import analyze_fresh as a

T, LAM, BETA, C, FIRST, WINDOW = 12, 0.1, 0.1, a.COST, a.FIRST, a.WINDOW
R = np.array([a.P[j] / a.P[i] / a.money(i, j) for i, j in zip(a.grid, a.grid[1:])])   # недельные доходности сверх денег

def rho(v):
    """(1 − λ)·среднее + λ·среднее худших 10% по последней оси, сценарии равновероятны."""
    s = np.sort(v, -1)
    m = BETA * v.shape[-1]
    k = int(m)
    return (1 - LAM) * v.mean(-1) + LAM * (s[..., :k].sum(-1) + (m - k) * s[..., k]) / m

def after(x, w):
    """Богатство после сделки от долей x к долям w; до сделки оно равно 1."""
    W = 1.0
    for _ in range(6):
        W = 1 - C * np.abs(w * np.expand_dims(W, -1) - x).sum(-1)
    return W

class Net:
    """Узлы (i/n, j/n), i + j ≤ n, и линейная интерполяция на треугольниках."""
    def __init__(self, n):
        i, j = np.array([(i, j) for i in range(n + 1) for j in range(n + 1 - i)]).T
        self.n, self.w = n, np.c_[i, j] / n
        self.at = np.zeros((n + 2, n + 2), int)
        self.at[i, j] = np.arange(len(i))
        self.move = after(self.w[:, None], self.w[None])      # узел до сделки × узел после сделки

    def locate(self, x):
        p = np.clip(x, 0, 1) * self.n
        i, j = np.floor(p + 1e-12).astype(int).clip(0, self.n).transpose(-1, *range(x.ndim - 1))
        f, g = (p[..., 0] - i).clip(0, 1), (p[..., 1] - j).clip(0, 1)
        low = f + g <= 1
        corner = np.where(low, self.at[i, j], self.at[(i + 1).clip(0, self.n), (j + 1).clip(0, self.n)])
        return (corner, self.at[i + 1, j], self.at[i, j + 1]), (np.where(low, 1 - f - g, f + g - 1), np.where(low, f, 1 - g), np.where(low, g, 1 - f))

class Plan:
    """Ценность решений первой недели при сценариях `S` (52 строки окна)."""
    def __init__(self, net, S):
        self.net, self.S, self.V = net, S, None
        G, x = self.grow(net.w)
        where = net.locate(x)
        self.Q = rho(G)                                        # последнее решение: дальше только доходность
        for _ in range(T - 1):
            self.V = (net.move * self.Q).max(1)
            self.Q = rho(G * self.mix(*where))

    def grow(self, w):
        parts = w[..., None, :] * self.S
        G = parts.sum(-1) + (1 - w.sum(-1))[..., None]
        return G, parts / G[..., None]

    def mix(self, k, f):
        return sum(self.V[i] * u for i, u in zip(k, f))

    def value(self, x, w):
        """Ценность перехода от долей x к долям w."""
        G, y = self.grow(w[None])
        return float(rho(G * self.mix(*self.net.locate(y)))[0] * after(x, w))

    def best(self, x):
        v = self.Q * after(x, self.net.w)
        w = self.net.w[v.argmax()]
        w, top = max(((z, self.value(x, z)) for z in (w, x)), key=lambda t: t[1])    # x — не торговать
        step = 1 / self.net.n
        while step > 1e-4:                                     # уточнение вокруг лучшего узла
            near = [w + step * np.array(d) for d in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, -1), (-1, 1))]
            near = [(z, self.value(x, z)) for z in near if z.min() >= 0 and z.sum() <= 1]
            z, v = max(near, key=lambda t: t[1])
            if v > top + 1e-13:
                w, top = z, v
            else:
                step /= 2
        return w, top

def main():
    sddp, same_day, base = a.Run("SDDP_l10"), a.Run("SDDP_l10_lag0"), a.Run("EW4")
    bound = {int(r["g"]) - a.FIRST_G: float(r["bound"]) for r in a.csv.DictReader(open(a.PATHS / "SDDP_l10_lag0.train.csv"))}
    print("# Решения SDDP против динамического программирования на сетке\n")
    a.head(["Шаг сетки", "Узлов", "Недобор ценности решений SDDP, наибольший", "Граница SDDP выше ценности сетки, доля", "Расстояние долей: среднее", "наибольшее",
            "Шарп по решениям сетки", "Шарп SDDP", "Разница с равными весами по решениям сетки", "Наибольшая разница недельной доходности"])
    for n in (20, 40, 80):
        net = Net(n)
        plan = {k: Plan(net, R[FIRST + k - WINDOW:FIRST + k]) for k in range(0, a.K, 4)}
        lost, over = [], []
        for k in range(a.K):                                   # при исполнении в день решения доли в файле и есть решение
            x = np.zeros(2)
            if k:
                x = same_day.w[k - 1, :2] * R[FIRST + k - 1]
                x = x / (x.sum() + same_day.w[k - 1, 2])
            p = plan[k - k % 4]
            top = p.best(x)[1]
            lost.append(top - p.value(x, same_day.w[k, :2]))
            over.append(bound[k] / top - 1)
        own, w = a.simulate_usd(lambda k, x: plan[k - k % 4].best(x)[0], weights=True)
        x = own - (sddp.G - 1)
        d = np.abs(np.c_[w, 1 - w.sum(1)] - sddp.w).sum(1)
        a.row(["%.4f" % (1 / n), len(net.w), "%.1e" % max(lost), "от %.1e до %.1e" % (min(over), max(over)), "%.5f" % d.mean(), "%.4f" % d.max(),
               "%.4f" % a.sharpe(x), "%.4f" % a.sharpe(sddp.x), "%.4f" % (a.sharpe(x) - a.sharpe(base.x)), "%.1e" % np.abs(own - sddp.r).max()])
        sys.stdout.flush()

if __name__ == "__main__":
    main()
