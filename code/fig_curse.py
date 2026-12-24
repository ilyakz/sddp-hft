#!/usr/bin/env python3
# Рисунок к разделу 6.6: thesis/img/curse.pdf — обещание модели, независимое дерево и лента при разном числе последователей.
# Данные: curse_fig.csv, который пишет exp_curse.py. Запуск: python3 fig_curse.py [папка с curse_fig.csv]
import csv, math, sys
from pathlib import Path
import fig_example as fe

src = Path(sys.argv[1]) if len(sys.argv) > 1 else fe.RES
with open(src / "curse_fig.csv") as f:
    data = list(csv.DictReader(f))
PANELS = [("rts", "RTS, 1 июля 2014 г.", "пункты на решение", (-16, 12), range(-15, 11, 5)),
          ("btc22", "BTCUSD, 22 октября 2020 г.", "центы на решение", None, None)]
SERIES = [("promise", "обещание модели", ("o", "+"), ()), ("indep", "независимое дерево", ("s", "-"), ()), ("tape", "запись торгов", ("t", "-"), (4, 2.5))]
BS = (3, 5, 8, 12, 24, 50)

def nice(lo, hi):
    step = next(s for s in (1, 2, 5, 10, 20, 50, 100) if (hi - lo) / s <= 7)
    a, b = math.floor(lo / step) * step, math.ceil(hi / step) * step
    return (a, b), range(a, b + 1, step)

f = fe.Fig("curse.pdf", 160, 64)
for k, (market, title, unit, lim, ticks) in enumerate(PANELS):
    rows = {(r["quantity"], int(r["B"])): (float(r["mean"]), float(r["lo"]), float(r["hi"])) for r in data if r["market"] == market}
    if not rows:
        sys.exit(f"нет данных {market}")
    if lim is None:
        shown = [v for (q, _), t in rows.items() if q in ("promise", "indep", "tape") for v in t]
        lim, ticks = nice(min(shown), max(shown))
    x0, y0, w, h = (13.5 + 81 * k) * fe.MM, 7 * fe.MM, 63 * fe.MM, 43 * fe.MM
    f.text(x0 + w / 2, y0 - 9, title)
    X, Y = f.panel(x0, y0, w, h, lambda v: .06 + .88 * math.log(v / 3) / math.log(50 / 3), lambda v, a=lim: (v - a[0]) / (a[1] - a[0]),
                   [(b, str(b)) for b in BS], [(t, str(t).replace("-", "−")) for t in ticks], "последователей у узла <i>B</i>", unit)
    f.line([(x0, Y(0)), (x0 + w, Y(0))], width=.8)
    for q, name, kind, dash in SERIES:
        pts = [(X(b), Y(rows[q, b][0])) for b in BS]
        f.line(pts, dash=dash)
        for b, p in zip(BS, pts):
            lo, hi = rows[q, b][1:]
            f.line([(p[0], Y(lo)), (p[0], Y(hi))], width=.7)
            f.mark(*p, kind)
    if k == 0:                                        # легенда в свободном углу первой панели
        for i, (q, name, kind, dash) in enumerate(SERIES):
            xx, yy = x0 + w - 112, y0 + h - 34 + 12.5 * i
            f.line([(xx, yy), (xx + 20, yy)], dash=dash)
            f.mark(xx + 10, yy, kind)
            f.text(xx + 25, yy, name, ha="l", halo=True)
f.s.finish()
