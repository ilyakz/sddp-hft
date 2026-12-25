#!/usr/bin/env python3
"""Независимая проверка симулятора исполнения: стакан и очередь — из check_replay.py (другая структура данных, написан по описанию),
цикл окна, учёт остатка и затрат — здесь, по описанию в PLAN.ru.md. Берёт только сырые решения стратегий (trace.csv) и пересчитывает итог.
  python3 check_exec.py ДЕНЬ"""
import csv, gzip, sys
from collections import defaultdict
from pathlib import Path
import numpy as np
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT.parent / 'code'))
from check_replay import Sim, OPT, BUY, SELL, TICK, Own
FEE_M, FEE_T, EDGE, G, HALF, DT = 0.0002, 0.00055, 5.0, 50.0, 0.5 - 1e-6, 5.0

def load(day):
    b = gzip.open(ROOT / 'bin' / f'btc_{day}.bin.gz').read()
    assert b[:4] == b'BTC1'; n, _, us0 = np.frombuffer(b, np.int64, 3, 4); p = 28; cols = []
    for t in ['u4', 'i1', 'i1'] + ['i4'] * 14:
        cols.append(np.frombuffer(b, t, n, p)); p += n * int(t[1])
    assert p == len(b)
    us = us0 + np.cumsum(cols[0].astype(np.int64))
    c = lambda x: np.cumsum(x.astype(np.int64))
    bb = c(cols[5]); return us, cols[1], cols[2], c(cols[3]), cols[4], bb, bb + cols[6], np.stack([c(x) for x in cols[7:]])

def main(day):
    us, typ, dr, price, vol, bb, ba, dep = load(day); t = us / 1e6
    # пары «заявка и её отмена» подряд не дольше 2 мс
    pair = (typ[:-1] == 0) & (typ[1:] == 2) & (dr[:-1] == dr[1:]) & (price[:-1] == price[1:]) & (vol[:-1] == vol[1:]) & (np.diff(us) <= 2000)
    ph = np.zeros(len(t), np.int8); last = -2
    for i in np.nonzero(pair)[0]:
        if i > last + 1 or last < 0: ph[i], ph[i + 1] = 1, 2; last = i
    acts = defaultdict(dict)
    for r in csv.DictReader(open(ROOT / 'results' / 'trace.csv')):
        a = acts[int(r['run'])].setdefault(int(r['rem']), dict(c=[], m=0.0, p=[]))
        if r['kind'] == 'm': a['m'] = float(r['lots'])
        elif r['kind'] != 'n': a[r['kind']].append((float(r['price']), float(r['lots'])))
    bad = tot = 0; worst = 0.0
    for r in csv.DictReader(open(ROOT / 'results' / 'trace_ref.csv')):
        T0, side, Q, N, lat = float(r['T0']), (BUY if r['side'] == '1' else SELL), float(r['Q']), int(r['N']), float(r['lat'])
        i, end = np.searchsorted(t, T0), np.searchsorted(t, T0 + N * DT); first = i
        good = lambda j: bb[j] > 0 and ba[j] > bb[j]
        g = [j for j in range(i, end) if good(j)]; lo, hi = min(bb[g]) - 30 * TICK, max(ba[g]) + 30 * TICK
        mid = (bb[g[0]] + ba[g[0]]) / 2; cm, ct = FEE_M * mid + EDGE, FEE_T * mid - EDGE
        s = Sim(r['cx'], 0.0, OPT); row = lambda j: (float(t[j]), int(typ[j]), int(dr[j]), int(price[j]), int(vol[j]), int(bb[j]), int(ba[j]), dep[0::2, j].tolist(), dep[1::2, j].tolist())
        s.sync(row(g[0])); paid = 0.0; got = dict(market=0.0, closed=0.0)
        passive = lambda: sum(f[3] for f in s.fills)
        left = lambda: Q - passive() - got['market'] - got['closed']
        def take(x, key):               # рыночная сделка по внешнему стакану; чего не хватило — возвращается
            nonlocal paid
            for p in sorted(s.ext[-side], reverse=side == SELL):
                y = min(x, s.ext[-side][p])
                if y <= 0: continue
                paid += y * (side * p + ct); got[key] += y; x -= y; s.set_ext_mo(-side, p, y)
                if x <= 1e-12: break
            return x
        def act(a):
            for p, x in a['c']:
                for o in [o for o in reversed(s.own) if o.price == p]:
                    y = min(x, o.qty); o.qty -= y; x -= y
                    if x <= 0: break
                rest = sum(o.qty for o in s.own if o.price == p)
                if 0 < rest < HALF:
                    for o in s.own:
                        if o.price == p: o.qty = 0.0
                s.sweep()
            x = min(float(round(a['m'])), left())
            if x >= HALF: take(x, 'market')
            extra = sum(o.qty for o in s.own) - left()          # заявок не больше остатка, лишнее снимается с дальних цен
            for p in sorted({o.price for o in s.own}, reverse=side == SELL):
                if extra <= 1e-9: break
                mine = [o for o in s.own if o.price == p]; x = min(sum(o.qty for o in mine), extra); extra -= x
                for o in reversed(mine):
                    y = min(x, o.qty); o.qty -= y; x -= y
                if 0 < sum(o.qty for o in mine) < HALF:
                    for o in mine: o.qty = 0.0
                s.sweep()
            b, k = s.best(BUY), s.best(SELL); b = b if b is not None else lo - TICK; k = k if k is not None else hi + TICK
            for p, x in a['p']:
                if p < 0 or not ((b - 4 * TICK <= p < k) if side == BUY else (b < p <= k + 4 * TICK)): continue
                x = min(x, left() - sum(o.qty for o in s.own))
                if x >= HALF: s.no += 1; s.own.append(Own(side, p, x, s.ext[side].get(p, 0.0), s.no))
        wait = None; done = N * DT
        for k in range(N):
            Tk = T0 + k * DT
            if wait and wait[0] <= Tk + 1e-9: act(wait[1]); wait = None
            if left() < HALF: done = k * DT; break
            a = acts[int(r['run'])].get(N - k)
            if a is not None:
                if lat == 0: act(a)
                else: wait = (Tk + lat, a)
            while i < end and t[i] < Tk + DT:
                if wait and t[i] >= wait[0]: act(wait[1]); wait = None
                if not ph[i] and good(i):
                    s.row = i; q = row(i)
                    (s.market if q[1] == 1 else s.limit if q[1] == 0 else s.cancel_ext)(*((q[2], float(q[4]), q[3]) if q[1] == 1 else (q[2], q[3], float(q[4]))))
                i += 1
                if i < len(t) and ph[i] != 2 and good(i): s.sync(row(i))
        if left() > 1e-6:
            s.own = []; x = take(left(), 'closed')
            if x > 1e-9: paid += x * (side * (hi if side == BUY else lo) + G + ct); got['closed'] += x
        paid += sum(f[3] * (side * f[2] + cm) for f in s.fills)
        cost = paid / Q - side * mid; tot += 1
        d = max(abs(cost - float(r['cost'])), *(abs(v - float(r[k])) / Q for k, v in (('passive', passive()), ('market', got['market']), ('closed', got['closed']))), abs(done - float(r['done'])))
        worst = max(worst, d)
        if d > 1e-5:
            bad += 1; print('расхождение', r['run'], r['name'], r['cx'], r['T0'], r['side'], 'затраты', cost, r['cost'], 'пассивно', passive(), r['passive'], 'закрыто', got['closed'], r['closed'], 'время', done, r['done'])
    print(f'прогонов {tot}, расхождений {bad}, наибольшее отличие {worst:.2e}')
main(sys.argv[1])
