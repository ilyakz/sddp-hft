#!/usr/bin/env python3
"""README figures as SVG, light and dark, English and Russian. Data: results/curse_fig.csv and the worked example of the paper.
    python3 docs/make_figures.py"""
import csv, math
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "img"
MODE = {"light": dict(bg="#ffffff", ink="#191919", soft="#666666", grid="#e6e6e6", zero="#9a9a9a", s=("#257de0", "#f47230", "#00b894")),
        "dark": dict(bg="#0d1117", ink="#efefef", soft="#9c9c9c", grid="#2a2f37", zero="#6b7280", s=("#338ced", "#e76624", "#00a888"))}
FONT = "-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif"

class Svg:
    def __init__(self, w, h, c, title):
        self.c, self.o = c, [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" font-family="{FONT}" role="img" aria-label="{escape(title)}">',
                             f'<rect width="{w}" height="{h}" rx="8" fill="{c["bg"]}"/>']
    def text(self, x, y, s, size=13, fill="soft", anchor="start", weight=400):
        self.o.append(f'<text x="{x:.1f}" y="{y:.1f}" font-size="{size}" fill="{self.c[fill]}" text-anchor="{anchor}" font-weight="{weight}">{escape(s)}</text>')
    def path(self, pts, color, width=2, dash=""):
        d = "M" + "L".join(f"{x:.1f} {y:.1f}" for x, y in pts)
        self.o.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{width}" stroke-linejoin="round" stroke-linecap="round"' + (f' stroke-dasharray="{dash}"' if dash else "") + "/>")
    def dot(self, x, y, color, r=4.5):
        self.o.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r}" fill="{color}" stroke="{self.c["bg"]}" stroke-width="2"/>')
    def save(self, name):
        (OUT / name).write_text("\n".join(self.o + ["</svg>\n"]), encoding="utf-8")

def axes(g, x, y, w, h, fx, fy, xt, yt, xlab, title):
    X, Y = (lambda v: x + fx(v) * w), (lambda v: y + h - fy(v) * h)
    g.text(x, y - 16, title, 14, "ink", weight=600)
    for v in yt:
        g.path([(x, Y(v)), (x + w, Y(v))], g.c["zero"] if v == 0 else g.c["grid"], 1)
        g.text(x - 8, Y(v) + 4, str(v).replace("-", "−"), 12, anchor="end")
    for v in xt:
        g.text(X(v), y + h + 18, str(v), 12, anchor="middle")
    g.text(x + w / 2, y + h + 38, xlab, 12, anchor="middle")
    return X, Y

T = {"en": dict(
        c1="Cost of one resting buy order (lower is better)", pa="Good and bad outcome equally likely", pb="Bad outcome more likely", v="order size", ex="exact cost", rel="2021 model", cut="“corrected” cut",
        c2="Profit per decision: what the model promises and what it gets", pr="promised by the model", ind="same decisions, independent scenarios", tp="same decisions, actual trading record", b="scenarios per tree node",
        rts="RTS index future, 1 July 2014, points", btc="BTCUSD, 22 October 2020, cents"),
     "ru": dict(
        c1="Затраты одной заявки на покупку (меньше — лучше)", pa="Хороший и плохой исход равновероятны", pb="Плохой исход вероятнее", v="объём заявки", ex="точные затраты", rel="модель 2021 года", cut="«исправленный» кат",
        c2="Прибыль на одно решение: сколько обещает модель и сколько получается", pr="обещание модели", ind="те же решения, независимые сценарии", tp="те же решения, запись торгов", b="сценариев у узла дерева",
        rts="Фьючерс РТС, 1 июля 2014, пункты", btc="BTCUSD, 22 октября 2020, центы")}

def legend(g, x, y, items):
    for name, color, dash in items:
        g.path([(x, y - 4), (x + 22, y - 4)], color, 2.5, dash)
        g.text(x + 29, y, name, 13, "ink")
        x += 29 + 7.4 * len(name) + 26

def costs(lang, mode):
    c, t = MODE[mode], T[lang]
    g = Svg(860, 370, c, t["c1"])
    g.text(24, 32, t["c1"], 17, "ink", weight=600)
    a, b, d = c["s"]
    legend(g, 24, 60, [(t["ex"], a, ""), (t["rel"], b, "7 5"), (t["cut"], d, "2 5")])
    for k, (title, f, r) in enumerate([(t["pa"], [(0, 0), (10, 10), (40, -5), (50, -5)], [(0, 0), (40, -20), (50, -20)]),
                                       (t["pb"], [(0, 0), (10, 20), (40, 12.5), (50, 12.5)], [(0, 0), (40, -10), (50, -10)])]):
        X, Y = axes(g, 60 + 410 * k, 110, 350, 200, lambda v: v / 50, lambda v: (v + 22) / 45, range(0, 51, 10), range(-20, 21, 10), t["v"], title)
        g.path([(X(u), Y(w)) for u, w in r], b, 2.5, "7 5")
        g.path([(X(u), Y(w)) for u, w in f], a, 2.5)
        if k:
            g.path([(X(0), Y(20)), (X(16), Y(-12))], d, 2.5, "2 5"); g.dot(X(5), Y(10), d)
    g.save(f"costs_{lang}_{mode}.svg")

def curse(lang, mode):
    c, t = MODE[mode], T[lang]
    rows = list(csv.DictReader(open(ROOT / "results" / "curse_fig.csv")))
    g = Svg(860, 390, c, t["c2"])
    g.text(24, 32, t["c2"], 17, "ink", weight=600)
    names = [("promise", t["pr"], c["s"][0], ""), ("indep", t["ind"], c["s"][1], ""), ("tape", t["tp"], c["s"][2], "7 5")]
    legend(g, 24, 60, [(n, col, dash) for _, n, col, dash in names])
    B = (3, 5, 8, 12, 24, 50)
    for k, (m, title, lo, hi, ticks) in enumerate([("rts", t["rts"], -16, 11, range(-15, 11, 5)), ("btc22", t["btc"], -3, 2.2, range(-3, 3))]):
        X, Y = axes(g, 60 + 410 * k, 116, 350, 210, lambda v: .03 + .94 * math.log(v / 3) / math.log(50 / 3), lambda v, lo=lo, hi=hi: (v - lo) / (hi - lo), B, ticks, t["b"], title)
        for q, _, col, dash in names:
            z = {int(r["B"]): [float(r[u]) for u in ("mean", "lo", "hi")] for r in rows if r["market"] == m and r["quantity"] == q}
            for b in B:
                g.path([(X(b), Y(z[b][1])), (X(b), Y(z[b][2]))], col, 1.2)
            g.path([(X(b), Y(z[b][0])) for b in B], col, 2.5, dash)
            for b in B:
                g.dot(X(b), Y(z[b][0]), col)
    g.save(f"promise_{lang}_{mode}.svg")

for lang in T:
    for mode in MODE:
        costs(lang, mode); curse(lang, mode)
