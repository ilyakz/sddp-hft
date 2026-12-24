#!/usr/bin/env python3
# Рисунки к разделу 4.5: thesis/img/example_cap.pdf (точная прибыль и предел V̄) и thesis/img/example_conv.pdf
# (сходимость границы SDDP). Данные: results/example_cap.csv, example_conv.csv.
# Запуск: python3 fig_example.py. Нужны numpy, pycairo и Pango; расчётов здесь нет, только средние и медианы по готовым CSV.
import csv, math, os, tempfile
from pathlib import Path

# Шрифт как в тексте диссертации (Computer Modern с кириллицей). Он ставится вместе с TeX, но система его не видит.
FONTS = "/usr/share/texlive/texmf-dist/fonts/opentype/public/cm-unicode"
_tmp = tempfile.TemporaryDirectory()
conf = Path(_tmp.name) / "fonts.conf"
conf.write_text(f'<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig><dir>{FONTS}</dir>'
                f'<cachedir>{_tmp.name}/cache</cachedir></fontconfig>')
os.environ["FONTCONFIG_FILE"] = str(conf)

import cairo, gi
import numpy as np
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Pango, PangoCairo

ROOT = Path(__file__).resolve().parent.parent
RES, IMG = ROOT / "results", ROOT / "thesis" / "img"
MM = 72 / 25.4
FAMILY = "CMU Serif"


def rows(name):
    with open(RES / name) as f:
        return list(csv.DictReader(f))


class Fig:
    def __init__(self, name, w, h):
        self.s = cairo.PDFSurface(str(IMG / name), w * MM, h * MM)
        self.c = cairo.Context(self.s)

    def text(self, x, y, markup, size=9, ha="c", va="c", angle=0, halo=False):
        c = self.c
        lay = PangoCairo.create_layout(c)
        PangoCairo.context_set_resolution(lay.get_context(), 72)
        lay.set_font_description(Pango.FontDescription(f"{FAMILY} {size}"))
        lay.set_markup(markup, -1)
        w, h = (q / Pango.SCALE for q in lay.get_size())
        ox, oy = -w * {"l": 0, "c": .5, "r": 1}[ha], -h * {"t": 0, "c": .5, "b": 1}[va]
        c.save()
        c.translate(x, y)
        c.rotate(angle)
        c.move_to(ox, oy)
        if halo:                         # белая обводка, чтобы линия под подписью не мешала читать
            PangoCairo.layout_path(c, lay)
            c.set_source_rgb(*(1,) * 3)
            c.set_line_width(3)
            c.set_line_join(cairo.LineJoin.ROUND)
            c.stroke()
            c.move_to(ox, oy)
        c.set_source_rgb(*(0,) * 3)
        PangoCairo.show_layout(c, lay)
        c.restore()

    def panel(self, x, y, w, h, fx, fy, xticks, yticks, xlabel, ylabel):
        """Оси слева и снизу, светлая сетка по y. Возвращает перевод значений в координаты листа."""
        X = lambda v: x + fx(v) * w
        Y = lambda v: y + h - fy(v) * h
        for v, lab in yticks:
            self.line([(x, Y(v)), (x + w, Y(v))], width=.4, gray=.85)
            self.text(x - 4, Y(v), lab, ha="r")
        self.line([(x, y), (x, y + h), (x + w, y + h)], width=.6)
        for v, lab in xticks:
            self.line([(X(v), y + h), (X(v), y + h + 3)], width=.6)
            self.text(X(v), y + h + 5, lab, va="t")
        self.text(x + w / 2, y + h + 18, xlabel, va="t")
        self.text(x - 31, y + h / 2, ylabel, angle=-math.pi / 2)
        return X, Y

    def line(self, pts, width=1.2, dash=(), gray=0):
        c = self.c
        c.set_source_rgb(*(gray,) * 3)
        c.set_line_width(width)
        c.set_dash(dash)
        c.set_line_join(cairo.LineJoin.ROUND)
        for i, p in enumerate(pts):
            (c.move_to if i == 0 else c.line_to)(*p)
        c.stroke()
        c.set_dash(())

    def blank(self, x, y, w, h):
        """Белый прямоугольник под легендой, чтобы сетка не проходила через подписи"""
        self.c.set_source_rgb(1, 1, 1)
        self.c.rectangle(x, y, w, h)
        self.c.fill()

    def mark(self, x, y, kind, r=3.2):
        """kind — форма (o, s, t) и заливка (+ чёрная, - белая)"""
        c = self.c
        shape, fill = kind
        if shape == "o":
            c.new_sub_path()
            c.arc(x, y, r, 0, 2 * math.pi)
        elif shape == "s":
            c.rectangle(x - r * .9, y - r * .9, 1.8 * r, 1.8 * r)
        else:
            c.move_to(x, y - r * 1.15)
            c.line_to(x + r * 1.1, y + r * .85)
            c.line_to(x - r * 1.1, y + r * .85)
            c.close_path()
        c.set_source_rgb(*(0 if fill == "+" else 1,) * 3)
        c.fill_preserve()
        c.set_source_rgb(*(0,) * 3)
        c.set_line_width(.9)
        c.stroke()


CAPS = (10, 25, 50, 100, 200, 400)


def pick(rs, cap, method, param=None, key="exact"):
    r = [q for q in rs if float(q["cap"]) == cap and q["method"] == method and (param is None or float(q["param"]) == param)]
    return np.array([float(q[key]) for q in sorted(r, key=lambda q: int(q["seed"]))])


def cap_figure():
    """Точная прибыль при разном пределе V̄: средние по зёрнам 1-10"""
    f = Fig("example_cap.pdf", 78, 58)
    ten = rows("example_cap.csv")
    x0, y0, w, h = 13.5 * MM, 3 * MM, 63 * MM, 44 * MM
    X, Y = f.panel(x0, y0, w, h, lambda v: .06 + .88 * math.log(v / 10) / math.log(40), lambda v: v / 95, [(v, str(v)) for v in CAPS],
                   [(v, str(v)) for v in range(0, 91, 15)], "предел объёма <i>V̄</i> (логарифмическая шкала)", "средняя точная прибыль")
    series = [("лучшая найденная", [pick(ten, V, "best").mean() for V in CAPS], ("o", "+"), ()),
              ("новая постановка", [pick(ten, V, "layers", V).mean() for V in CAPS], ("s", "-"), ()),
              ("исходная ЛП, <i>h</i> = 1", [pick(ten, V, "old", 1).mean() for V in CAPS], ("t", "-"), (4, 2.5))]
    for name, ys, kind, dash in series:
        print(name, [round(float(v), 2) for v in ys])
        pts = [(X(V), Y(v)) for V, v in zip(CAPS, ys)]
        f.line(pts, dash=dash)
        for p in pts:
            f.mark(*p, kind)
    f.blank(x0 + w - 115, y0 + h - 41, 118, 39)
    for i, (name, _, kind, dash) in enumerate(series):
        xx, yy = x0 + w - 112, y0 + h - 34 + 12.5 * i
        f.line([(xx, yy), (xx + 20, yy)], dash=dash)
        f.mark(xx + 10, yy, kind)
        f.text(xx + 25, yy, name, ha="l")
    f.s.finish()


def conv_figure():
    """Относительная разность границы SDDP и значения LP: медиана и наибольшая по десяти деревьям, задача 1x10"""
    f = Fig("example_conv.pdf", 78, 58)
    rs = rows("example_conv.csv")
    lo, hi, xmax = -6, 4, 130
    x0, y0, w, h = 13.5 * MM, 3 * MM, 63 * MM, 44 * MM
    X, Y = f.panel(x0, y0, w, h, lambda v: v / xmax, lambda v: (v - lo) / (hi - lo), [(v, str(v)) for v in range(0, xmax + 1, 25)],
                   [(k, f"10<sup>{str(k).replace('-', '−')}</sup>" if k else "1") for k in range(lo, hi + 1, 2)],
                   "номер итерации", "относительная разность")
    f.blank(x0 + w - 114, y0 - 1, 117, 52)
    for j, (lam, beta, dash, name) in enumerate((("0", "1", (), "<i>λ</i> = 0"), ("0.7", "0.5", (4, 2), "<i>λ</i> = 0,7"))):
        r = [q for q in rs if q["config"] == "1x10" and q["lambda"] == lam and q["beta"] == beta]
        curves = []
        for s in sorted({int(q["seed"]) for q in r}):
            g = [max(float(q["rel_gap"]), 1e-12) for q in sorted((q for q in r if int(q["seed"]) == s), key=lambda q: int(q["iteration"]))]
            curves.append((g + [g[-1]] * xmax)[:xmax])      # после остановки разность уже не больше 1e-6
        curves = np.array(curves)
        f.c.save()
        f.c.rectangle(x0, y0, w, h)
        f.c.clip()
        for i, (g, wd, what) in enumerate(((np.median(curves, axis=0), 1.9, "медиана"), (curves.max(axis=0), .7, "наибольшая"))):
            f.line([(X(i + 1), Y(math.log10(v))) for i, v in enumerate(g)], width=wd, dash=dash)
            xx, yy = x0 + w - 111, y0 + 6 + 12.5 * (2 * j + i)
            f.line([(xx, yy), (xx + 20, yy)], width=wd, dash=dash)
            f.text(xx + 25, yy, f"{what}, {name}", ha="l")
            print(f"λ = {lam}, {what}: не больше 1e-6 с итерации", int(np.argmax(g <= 1e-6)) + 1, "из", len(curves), "деревьев")
        f.c.restore()
    f.s.finish()


if __name__ == "__main__":
    cap_figure()
    conv_figure()
