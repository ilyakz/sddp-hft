#!/usr/bin/env python3
"""Независимая проверка симулятора исполнения (replay.jl + engine.jl) на реальной ленте RTS, стратегия «лесенка».

Написано по описаниям допущений в replay.jl, а не по коду. Структура данных другая:
  * внешний стакан — просто объём на цене (словарь цена -> лоты), без очереди заявок;
  * у каждой собственной заявки хранится «объём впереди» A — сколько внешних лотов стоит перед ней на её цене;
  * порядок своих заявок между собой задаёт номер подачи.
В replay.jl вместо этого одна общая очередь FIFO из внешних и собственных заявок на каждой цене.

Правила для A:
  подача                    A = весь внешний объём цены;
  РО съел на цене x внешних A -= min(A, x);
  внешний объём стал меньше, E -> E1:  cx=back  A = min(A, E1);   cx=prop  A *= E1/E;
  внешний объём вырос       A не меняется (новое встаёт позади).

РО не идёт дальше своей цены из ленты; если в её пределах объёма не хватило, остаток встаёт в стакан на этой цене
(его показывает следующий снимок). Первая версия replay.jl проводила РО через весь стакан, и эта проверка нашла ошибку.
Соглашения, которых нет в описании допущений, собраны в OPT и в константах рядом.

Запуск (эталоны пишет check_replay_ref.jl; строки позже 14:00 не читаются):
  python3 check_replay.py эталон.csv исполнения.csv
По умолчанию 24 окна [12:00, 14:00); для [10:00, 12:00) у обеих программ задать START_HOUR=10.
Код возврата 0, если совпали прибыль, объём, позиция перед закрытием и каждое исполнение во всех окнах.
"""
import csv
import math
import multiprocessing as mp
import os
import sys
from bisect import bisect_left
from collections import defaultdict
from pathlib import Path

TICK = 10
DATA = Path(__file__).resolve().parents[1] / "data" / "ordint_01072014.txt"
EPS = 1e-9
BUY, SELL = 1, -1


# ---------------------------------------------------------------- данные
def load(t_from, t_to, path=DATA):
    """Строки ленты с временем в [t_from, t_to): (t, тип, направление, цена, объём, бид, аск, [b1..b5], [a1..a5])."""
    out = []
    h_from, h_to = int(t_from // 3600), int(math.ceil(t_to / 3600))
    with open(path, "rb") as f:
        for line in f:
            h = int(line[11:13])
            if h < h_from:
                continue
            if h >= h_to:
                break
            p = line.split()
            t = h * 3600 + int(p[4]) * 60 + int(p[5]) + int(p[6]) / 1000
            if t < t_from or t >= t_to:
                continue
            z = [int(x) for x in p[7:23]]
            out.append((t, z[0], z[1], z[2], z[3], z[4], z[5], z[6::2], z[7::2]))
    return out


def phantom(rows):
    """Пара «лимитная и её отмена» подряд, не дольше 2 мс, те же сторона, цена и объём. 1 — заявка, 2 — отмена, 0 — обычная.
    Время в ленте — целые миллисекунды, сравниваются они же: в двоичных дробях разность ровно в 2 мс бывает больше 0.002."""
    m = bytearray(len(rows))
    i = 0
    while i + 1 < len(rows):
        a, b = rows[i], rows[i + 1]
        if a[1] == 0 and b[1] == 2 and a[2:5] == b[2:5] and round((b[0] - a[0]) * 1000) <= 2:
            m[i], m[i + 1] = 1, 2
            i += 2
        else:
            i += 1
    return m


def good(r):
    return r[5] > 0 and r[6] > r[5]


# ---------------------------------------------------------------- стакан
class Own:
    __slots__ = ("side", "price", "qty", "ahead", "no")

    def __init__(self, side, price, qty, ahead, no):
        self.side, self.price, self.qty, self.ahead, self.no = side, price, qty, ahead, no


class Sim:
    """ext[BUY] — внешние биды, ext[SELL] — внешние аски; own — живые собственные заявки в порядке подачи."""

    def __init__(self, cx, c, opt):
        self.ext = {BUY: {}, SELL: {}}
        self.own = []
        self.cx, self.c, self.opt = cx, c, opt
        self.pos = 0.0
        self.cash = 0.0
        self.vol = 0.0
        self.no = 0
        self.fills = []
        self.row = -1
        self.count = defaultdict(int)

    # ---- внешний объём
    def best(self, side):
        ps = [p for p, v in self.ext[side].items() if v > EPS]
        return (max(ps) if side == BUY else min(ps)) if ps else None

    def set_ext(self, side, p, new):
        book = self.ext[side]
        old = book.get(p, 0.0)
        if new < old - EPS:
            for o in self.own:
                if o.side == side and o.price == p:
                    o.ahead = min(o.ahead, new) if self.cx == "back" else o.ahead * new / old
        if new > EPS:
            book[p] = new
        else:
            book.pop(p, None)

    def sync(self, r):
        for side, top, vols in ((BUY, r[5], r[7]), (SELL, r[6], r[8])):
            book = self.ext[side]
            stale = [p for p in book if (p - top) * side > 0]
            for p in stale:
                self.set_ext(side, p, 0.0)
            for j in range(5):
                p = top - side * j * TICK
                v = vols[j]
                if book.get(p, 0.0) != v:
                    self.set_ext(side, p, float(v))

    # ---- исполнения собственных заявок
    def trade(self, o, x):
        o.qty -= x
        self.pos += o.side * x
        self.cash -= o.side * x * o.price + self.c * x
        self.vol += x
        self.fills.append((self.row, o.side, o.price, x))

    def sweep(self):
        self.own = [o for o in self.own if o.qty > EPS]

    def market(self, d, vol, limit):
        """РО направления d идёт по заявкам стороны -d от лучшей цены вглубь."""
        side = -d
        book = self.ext[side]
        mine = [o for o in self.own if o.side == side]
        if not mine:
            # Своих нет: достаточно снять объём с внешнего стакана
            for p in sorted(book, reverse=side == BUY):
                if vol <= EPS or (self.opt["mo_limit"] and (p - limit) * side < 0):
                    break
                x = min(vol, book[p])
                vol -= x
                self.set_ext_mo(side, p, x)
            return
        prices = sorted(set(book) | {o.price for o in mine}, reverse=side == BUY)
        for p in prices:
            if vol <= EPS or (self.opt["mo_limit"] and (p - limit) * side < 0):
                break
            eaten = 0.0
            for o in mine:              # порядок подачи
                if o.price != p:
                    continue
                x = min(vol, max(0.0, o.ahead - eaten))
                eaten += x
                vol -= x
                if vol <= EPS:
                    break
                x = min(vol, o.qty)
                vol -= x
                self.trade(o, x)
                if vol <= EPS:
                    break
            x = min(vol, max(0.0, book.get(p, 0.0) - eaten))
            eaten += x
            vol -= x
            self.set_ext_mo(side, p, eaten)
        self.sweep()

    def set_ext_mo(self, side, p, eaten):
        if eaten <= 0:
            return
        book = self.ext[side]
        left = book.get(p, 0.0) - eaten
        for o in self.own:
            if o.side == side and o.price == p:
                o.ahead = max(0.0, o.ahead - eaten)
        if left > EPS:
            book[p] = left
        else:
            book.pop(p, None)

    def limit(self, d, p, vol):
        """Внешний ЛО направления d. Если цена дошла до собственных заявок другой стороны, исполняется о них по их ценам."""
        opp = self.best(-d)
        if opp is not None and (p - opp) * d >= 0:
            self.count["лимитная пересекает внешнюю"] += 1
            if not self.opt["cross_ext_fills"]:
                return
        hit = [o for o in self.own if o.side == -d and (p - o.price) * d >= 0]
        if hit:
            hit.sort(key=lambda o: (o.price * d, o.no))
            for o in hit:
                if vol <= EPS:
                    break
                x = min(vol, o.qty)
                vol -= x
                self.trade(o, x)
            self.sweep()
        if vol > EPS:
            self.ext[d][p] = self.ext[d].get(p, 0.0) + vol

    def cancel_ext(self, d, p, vol):
        old = self.ext[d].get(p, 0.0)
        if old > 0:
            self.set_ext(d, p, max(0.0, old - vol))

    # ---- действия стратегии
    def apply(self, act, vmax):
        cancels, posts = act
        for side, p, q in cancels:
            left = q
            for o in [o for o in reversed(self.own) if o.side == side and o.price == p]:
                x = min(left, o.qty)
                o.qty -= x
                left -= x
                if left <= EPS:
                    break
            self.sweep()
        for side, p, q in posts:
            b, a = self.best(BUY), self.best(SELL)
            mine, other = (b, a) if side == BUY else (a, b)
            if mine is None or (mine - p) * side > 4 * TICK:
                self.count["отклонено: глубже 5 уровней"] += 1
                continue
            if other is not None and (p - other) * side >= 0:
                self.count["отклонено: пересекает внешнюю"] += 1
                continue
            if any(o.side == -side and (p - o.price) * side >= 0 for o in self.own):
                self.count["отклонено: пересекает свою"] += 1
                continue
            q = min(q, vmax - sum(o.qty for o in self.own if o.side == side and o.price == p))
            if q < self.opt["min_lot"]:
                continue
            self.no += 1
            self.own.append(Own(side, p, q, self.ext[side].get(p, 0.0), self.no))

    def close(self, G):
        """Позиция закрывается РО по внешнему стакану; что не поместилось — по худшей известной цене со штрафом G."""
        d = SELL if self.pos > 0 else BUY
        left = abs(self.pos)
        if left <= EPS:
            return
        side = -d
        last = None
        for p in sorted(self.ext[side], reverse=side == BUY):
            x = min(left, self.ext[side][p])
            self.cash -= d * x * p + self.c * x
            self.vol += x
            left -= x
            last = p
            if left <= EPS:
                break
        if left > EPS:
            self.count["закрытие глубже стакана"] += 1
            if self.opt["grid"] is not None:
                last = self.opt["grid"][0 if side == BUY else 1]
            elif last is None:
                raise RuntimeError("закрывать не о что")
            self.cash -= d * left * (last + d * G)      # комиссия входит в надбавку G
            self.vol += left
        self.pos = 0.0


# ---------------------------------------------------------------- лесенка
def ladder(sim, q, k, off, smax, persist):
    b, a = sim.best(BUY), sim.best(SELL)
    want = set()
    if sim.pos < smax - LOT_TOL and b is not None:
        want |= {(BUY, b - (off + j) * TICK) for j in range(k)}
    if sim.pos > -smax + LOT_TOL and a is not None:
        want |= {(SELL, a + (off + j) * TICK) for j in range(k)}
    have = defaultdict(float)
    for o in sim.own:
        have[o.side, o.price] += o.qty
    cancels, posts = [], []
    for (s, p) in have:
        if not persist or (s, p) not in want:
            cancels.append((s, p, math.inf))
    for s, p in sorted(want, key=lambda z: (-z[0], abs(z[1] - (b if z[0] == BUY else a)))):
        need = q - (have.get((s, p), 0.0) if persist else 0.0)
        if need >= sim.opt["min_lot"]:
            posts.append((s, p, need))
    return cancels, posts


# ---------------------------------------------------------------- окно
# Соглашения, которых не было в описании; значения по умолчанию взяты из replay.jl после разбора расхождений.
LOT_TOL = 1e-6              # допуск сравнения лотов с пределом позиции и с половиной лота (важно только при cx=prop: лоты дробные)
OPT = dict(
    mo_limit=True,          # РО не идёт дальше своей цены; False — первая, ошибочная версия replay.jl
    cross_ext_fills=True,   # на 24 окнах 12:00-14:00 лимитных, пересекающих внешнюю лучшую цену, не встретилось
    last_decision=False,    # решение в начале последнего периода не принимается (важно только при delay=0)
    min_lot=0.5 - LOT_TOL,  # заявка меньше половины лота не подаётся (важно только при cx=prop)
    grid="julia",           # нехватка стакана при закрытии: край сетки окна (30 шагов за крайними ценами) и ещё G;
)                           # None — последняя известная цена и ещё G


def run_window(rows, ph, lo, T0, N, dt, *, q, k, off, smax, persist, c, G, cx, delay, vmax, opt=OPT):
    """lo — номер первой строки с временем не раньше T0."""
    n = len(rows)
    i = lo
    if i >= n or rows[i][0] >= T0 + N * dt:
        return None
    if opt["grid"] == "julia":
        j, lo_bid, hi_ask = i, math.inf, -math.inf
        while j < n and rows[j][0] < T0 + N * dt:
            if good(rows[j]):
                lo_bid, hi_ask = min(lo_bid, rows[j][5]), max(hi_ask, rows[j][6])
            j += 1
        opt = dict(opt, grid=(lo_bid - 30 * TICK, hi_ask + 30 * TICK))
    sim = Sim(cx, c, opt)

    def sync_to(j):
        # строка-отмена фантомной пары показывает стакан с выброшенной заявкой
        if j < n and ph[j] != 2 and good(rows[j]):
            sim.sync(rows[j])

    sync_to(i)
    waiting = None
    for step in range(N):
        if waiting is not None:
            sim.apply(waiting, vmax)
            waiting = None
        if step == N - 1 and not opt["last_decision"]:
            act = None
        else:
            act = ladder(sim, q, k, off, smax, persist)
        if act is None:
            pass
        elif delay:
            waiting = act
        else:
            sim.apply(act, vmax)
        t1 = T0 + (step + 1) * dt
        while i < n and rows[i][0] < t1:
            r = rows[i]
            if not ph[i] and good(r):       # событие при негодном снимке (бид не ниже аска) пропускается
                sim.row = i
                if r[1] == 1:
                    sim.market(r[2], float(r[4]), r[3])
                elif r[1] == 0:
                    sim.limit(r[2], r[3], float(r[4]))
                else:
                    sim.cancel_ext(r[2], r[3], float(r[4]))
            i += 1
            sync_to(i)
    inv, own_vol = sim.pos, sim.vol
    sim.close(G)
    return dict(pnl=sim.cash, vol=sim.vol, fills=own_vol, inv=inv, log=sim.fills, count=sim.count)


# ---------------------------------------------------------------- сравнение с эталоном
G_REF, C_REF, WIN = 50.0, 3.0, 300.0
T_REF = 3600.0 * int(os.environ.get("START_HOUR", "12"))      # начало первого из 24 окон
FIELDS = ("pnl", "vol", "fills", "inv")


_shared = {}


def _job(r):
    """Один прогон окна по строке эталона."""
    rows, ph, starts, opt = _shared["rows"], _shared["ph"], _shared["starts"], _shared["opt"]
    dt, m, V = float(r["dt"]), int(r["win"]), float(r["vmax"])
    w = run_window(rows, ph, starts[m - 1], T_REF + (m - 1) * WIN, round(WIN / dt), dt, q=V, k=int(r["k"]), off=int(r["off"]),
                   smax=float(r["smax"]), persist=r["persist"] == "true", c=C_REF, G=G_REF, cx=r["cx"],
                   delay=int(r["delay"]), vmax=V, opt=opt)
    w["count"] = dict(w["count"])
    return w


def first_difference(mine, theirs):
    """Первое несовпадающее исполнение. Крошки объёма (до 1e-6 лота) в журналах пропускаются."""
    mine = [f for f in mine if f[3] > 1e-6]
    theirs = [f for f in theirs if f[3] > 1e-6]
    for j in range(max(len(mine), len(theirs))):
        a = mine[j] if j < len(mine) else None
        b = theirs[j] if j < len(theirs) else None
        if a is None or b is None or a[:3] != b[:3] or abs(a[3] - b[3]) > 1e-6:
            return a, b
    return None


def compare(ref_path, fills_path, only_cx=None, opt=OPT, verbose=True, procs=4):
    rows = load(T_REF, T_REF + 24 * WIN)
    times = [r[0] for r in rows]
    _shared.update(rows=rows, ph=phantom(rows), opt=opt, starts=[bisect_left(times, T_REF + m * WIN) for m in range(24)])
    ref = [r for r in csv.DictReader(open(ref_path)) if not only_cx or r["cx"] == only_cx]
    ref_fills = defaultdict(list)
    for f in csv.DictReader(open(fills_path)):
        ref_fills[f["cx"], f["vmax"], int(f["cfg"]), int(f["win"])].append(
            (int(f["row"]), int(f["side"]), float(f["price"]), float(f["qty"])))
    with mp.get_context("fork").Pool(procs) as pool:
        res = pool.map(_job, ref, chunksize=8)
    cfgs = {}
    groups = defaultdict(list)
    diffs = []
    for r, w in zip(ref, res):
        key = (r["k"], r["off"], r["smax"], r["persist"], r["delay"], r["dt"])
        cfg = cfgs.setdefault((r["cx"], r["vmax"]), {}).setdefault(key, len(cfgs[r["cx"], r["vmax"]]) + 1)
        m = int(r["win"])
        gap = {f: w[f] - float(r[f]) for f in FIELDS}
        first = first_difference(w["log"], ref_fills[r["cx"], r["vmax"], cfg, m])
        same = all(abs(gap[f]) < 1e-6 for f in FIELDS) and first is None
        g = (r["cx"], r["vmax"], cfg) + key
        groups[g].append((same, w["pnl"], float(r["pnl"]), gap, w["count"]))
        if not same:
            diffs.append((g, m, gap, first))
    if verbose:
        print("cx    Vmax cfg  k off Smax persist delay dt | окон совпало | средняя прибыль Python / Julia | макс |разница|")
        for g, v in groups.items():
            n = len(v)
            print(f"{g[0]:5s} {g[1]:>4s} {g[2]:3d}  {g[3]} {g[4]:>3s} {g[5]:>4s} {g[6]:>7s} {g[7]:>5s} {g[8]:>3s} | {sum(x[0] for x in v):2d} из {n:2d} | "
                  f"{sum(x[1] for x in v) / n:10.3f} / {sum(x[2] for x in v) / n:10.3f} | {max(abs(x[3]['pnl']) for x in v):.6g}")
    tot = sum(len(v) for v in groups.values())
    ok = sum(x[0] for v in groups.values() for x in v)
    print(f"ИТОГО: совпало {ok} из {tot} прогонов окон (прибыль, объём, исполнения, позиция)")
    return groups, diffs


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    _, diffs = compare(sys.argv[1], sys.argv[2])
    for g, m, gap, first in diffs[:40]:
        print("  расходится", g, "окно", m, {f: round(x, 6) for f, x in gap.items()}, "первое отличие (Python, Julia):", first)
    sys.exit(1 if diffs else 0)
