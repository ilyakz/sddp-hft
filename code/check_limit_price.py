#!/usr/bin/env python3
"""Числа раздела 5.6 об ошибке с предельной ценой рыночного ордера.

    python3 check_limit_price.py > ../results/impl_limit_price.txt       (около минуты)

1. Лента RTS 10:00–14:00: у скольких РО видимого объёма в пределах предельной цены меньше объёма ордера и показывает ли
   следующий снимок ровно этот остаток по предельной цене.
2. Сетка из 1152 лесенок на 48 окнах 10:00–14:00: средняя прибыль и объём с ошибкой, с исправлением одной предельной цены
   и текущим кодом. Первые два варианта сохранены средними по окнам в ../results/impl_ladder_before.csv (посчитаны при
   нулевой комиссии), третий берётся из ../results/rts_ladder_w*.csv.
Строки ленты позже 14:00 не читаются.
"""
import csv
import glob
from collections import defaultdict
from pathlib import Path

import check_replay as cr

RES = Path(__file__).resolve().parent.parent / "results"


def tape():
    rows = cr.load(10 * 3600, 14 * 3600)
    n = vol = short = extra = shown = bad = deep = 0
    for r, s in zip(rows, rows[1:]):
        if r[1] != 1 or not cr.good(r):
            continue
        d, lim, x = r[2], r[3], r[4]
        n += 1
        vol += x
        best, queue = (r[6], r[8]) if d == 1 else (r[5], r[7])          # встречная сторона
        if (lim - best) * d < 0:
            continue                                                    # цена РО не достаёт до лучшей встречной
        if (lim - (best + d * 5 * cr.TICK)) * d >= 0:
            deep += 1                                                   # предел глубже пяти уровней, снимка не хватает
            continue
        avail = sum(q for j, q in enumerate(queue) if (lim - (best + d * j * cr.TICK)) * d >= 0)
        if x <= avail:
            continue
        short += 1
        extra += x - avail
        own, q1 = (s[5], s[7][0]) if d == 1 else (s[6], s[8][0])        # лучшая цена на стороне РО в следующем снимке
        if not cr.good(s):
            bad += 1
        elif own == lim and q1 == x - avail:
            shown += 1
    print("Лента RTS, 10:00–14:00")
    print(f"  рыночных ордеров {n}, их объём {vol}")
    print(f"  видимого объёма в пределах цены не хватило: {short}, лишний объём {extra} ({100 * extra / vol:.1f}%)")
    print(f"  следующий снимок показывает ровно остаток по предельной цене: {shown}")
    print(f"  следующий снимок непригоден (лучший бид не ниже лучшего аска): {bad}")
    print(f"  предельная цена глубже пяти видимых уровней, проверить нельзя: {deep}")


def ladders():
    old, only = {}, {}
    for r in csv.DictReader(open(RES / "impl_ladder_before.csv")):
        k = tuple(r[c] for c in ("Vmax", "delay", "k", "off", "smax", "persist", "dt"))
        old[k] = float(r["pnl_error"]), float(r["vol_error"])
        only[k] = float(r["pnl_limit"]), float(r["vol_limit"])
    acc = defaultdict(list)
    for f in glob.glob(str(RES / "rts_ladder_w*.csv")):
        for r in csv.reader(open(f)):
            if r[0] != "Vmax":
                acc[tuple(r[:7])].append((float(r[8]), float(r[9])))
    assert set(acc) == set(old) and all(len(v) == 48 for v in acc.values()), "сетка лесенок посчитана не полностью"
    new = {k: tuple(sum(c) / 48 for c in zip(*v)) for k, v in acc.items()}

    print("\nСетка лесенок: средняя прибыль на окно, пункты")
    for name, g in (("исправлена только предельная цена", only), ("текущий код", new)):
        for c in (0, 3):
            diff = [(g[k][0] - c * g[k][1]) - (old[k][0] - c * old[k][1]) for k in old]
            print(f"  {name}, комиссия {c}: уменьшилась у {sum(x < 0 for x in diff)} из {len(diff)}, в среднем на {-sum(diff) / len(diff):.1f}")
        v0, v1 = (sum(x[1] for x in q.values()) for q in (old, g))
        print(f"  {name}: суммарный объём торговли меньше на {100 * (1 - v1 / v0):.1f}%")
    print("\nЛучшая лесенка для каждой тройки «объём, комиссия, задержка», текущий код против кода с ошибкой")
    changed = larger = 0
    for V in ("1.0", "5.0", "10.0"):
        for c in (0, 3):
            for delay in "01":
                ks = [k for k in old if k[0] == V and k[1] == delay]
                net = lambda g, k: g[k][0] - c * g[k][1]
                a, b = max(ks, key=lambda k: net(old, k)), max(ks, key=lambda k: net(new, k))
                drop = net(old, a) - net(new, a)
                mean = sum(net(old, k) - net(new, k) for k in ks) / len(ks)
                changed += a != b
                larger += drop > mean
                print(f"  V={V:>4} c={c} задержка {delay}: была {'/'.join(a[2:])}, стала {'/'.join(b[2:])}{'  ДРУГАЯ' if a != b else ''}"
                      f" | прибыль прежней упала на {drop:.1f}, в среднем по сетке на {mean:.1f}")
    print(f"  сменилась в {changed} случаях из 12; прежняя теряет больше среднего в {larger} из 12")


if __name__ == "__main__":
    tape()
    ladders()
