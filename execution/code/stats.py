#!/usr/bin/env python3
"""Статистика проверки: python3 stats.py НАБОР [дни...]. Затраты в базисных пунктах; наблюдение — начало окна (покупка и продажа усреднены,
зёрна усреднены). Интервалы: круговой бутстрап внутри дня блоками по 12 начал (час; окна по 15 минут перекрываются), дни берутся все."""
import sys, glob, csv, math
from collections import defaultdict
from pathlib import Path
import numpy as np
R = str(Path(__file__).resolve().parents[1] / 'results') + '/'
def load(kind, days, Q=1000.0):
    acc = defaultdict(list); info = defaultdict(list)
    for day in days:
        files = sorted(glob.glob(R + f'final_{kind}_{day}_?.csv')); assert files, day
        for f in files:
            for r in csv.DictReader(open(f, encoding='utf8')):
                if float(r['Q']) != Q: continue
                acc[r['strat'], day, float(r['T0']), int(r['side'])].append(float(r['cost_bp']))
                info[r['strat']].append((float(r['passive']) / Q, float(r['done']), 1000 * float(r['tau_mean']), int(r['late'])))
    starts = {d: sorted({k[2] for k in acc if k[1] == d}) for d in days}; names = sorted({k[0] for k in acc})
    x = {s: {d: np.array([(np.mean(acc[s, d, t, 1]) + np.mean(acc[s, d, t, 2])) / 2 for t in starts[d]]) for d in days} for s in names}
    return x, info
def boot(diff, B=20000, L=12, seed=1):
    """diff: день -> массив. Среднее по всем наблюдениям; распределение среднего при блочном бутстрапе."""
    rng = np.random.default_rng(seed); n = sum(map(len, diff.values())); s = np.zeros(B)
    for v in diff.values():
        m = len(v); k = math.ceil(m / L); c = np.concatenate([[0.0], np.cumsum(np.concatenate([v, v[:L]]))])
        st = rng.integers(0, m, (B, k)); last = m - (k - 1) * L
        s += (c[st[:, :-1] + L] - c[st[:, :-1]]).sum(1) + c[st[:, -1] + last] - c[st[:, -1]]
    return np.concatenate(list(diff.values())).mean(), s / n
def test(diff):
    m, b = boot(diff); se = b.std(); lo, hi = np.quantile(b, [0.025, 0.975])
    p = min(1.0, 2 * max(1 / len(b), min((b - m >= abs(m)).mean() + (b - m <= -abs(m)).mean(), 1.0) / 2)); d = [v.mean() for v in diff.values()]
    t = np.mean(d) / (np.std(d, ddof=1) / math.sqrt(len(d))) if len(d) > 1 else float('nan')
    return m, lo, hi, se, p, d, t
def main():
    kind = sys.argv[1]; days = sys.argv[2:] or [f'2026-{m:02d}-01' for m in range(6, 11)]
    for Q in ([100.0, 300.0, 3000.0] if kind == 'qty' else [1000.0]):
        x, info = load(kind, days, Q); print(f'== {kind}, объём {Q:.0f} лотов, дни {", ".join(days)}; начал {sum(len(v) for v in next(iter(x.values())).values())}')
        for s in x:
            m, lo, hi, *_ , d, _ = test(x[s]); q = np.mean(info[s], 0)
            print(f'{s:16s} {m:6.3f} [{lo:.3f}; {hi:.3f}]  по дням ' + ' '.join(f'{a:.2f}' for a in d) + f'  пассивно {q[0]:.3f}  время {q[1]:.0f} с  решение {q[2]:.0f} мс')
        H = [('И1', 'лучшее правило', 'равномерно'), ('И2', 'модель', 'у лучшей цены'), ('И3', 'модель', 'лучшее правило'), ('И4', 'модель', 'близорукая')]
        res = [(h, a, b, test({d: x[a][d] - x[b][d] for d in days})) for h, a, b in H if a in x and b in x]
        order = sorted(range(len(res)), key=lambda i: res[i][3][4]); adj = {}; run = 0.0
        for r, i in enumerate(order): run = max(run, min(1.0, (len(res) - r) * res[i][3][4])); adj[i] = run
        for i, (h, a, b, (m, lo, hi, se, p, d, t)) in enumerate(res):
            print(f'{h}: {a} − {b}: {m:+.3f} [{lo:+.3f}; {hi:+.3f}] б.п., p = {p:.4f}, с поправкой Холма {adj[i]:.4f}; по дням ' + ' '.join(f'{v:+.2f}' for v in d) + f'; t по дням {t:.1f}')
if __name__ == '__main__': main()
