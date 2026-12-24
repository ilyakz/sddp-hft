#!/usr/bin/env python3
"""Статистика опыта на RTS (раздел А плана) по файлам, которые пишет exp_rts.jl. Сам ничего не моделирует.

Запуск:  python3 exp_rts.py [папка]      (по умолчанию ../results)
Вход:    rts_val_w*.csv, rts_final_w*.csv, rts_frozen.toml
Выход:   rts_summary.txt, rts_summary.json в той же папке

Единица наблюдения — окно. Прибыль модели в окне сначала усредняется по зёрнам сценариев, и только потом считаются
среднее и интервалы по окнам: зёрна одного окна не независимы, они видят один и тот же рынок.
"""
import csv
import glob
import io
import json
import math
import os
import sys
import tomllib

import numpy as np

DIR = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "results")
NB = 20000              # повторов бутстрапа
BLOCK = 4               # длина блока, окна (20 минут); обычное правило n^(1/3) при 56 окнах
MAIN = (5.0, 3.0, "prop")       # главный запуск плана: Vmax, комиссия, режим отмен
TEXT = {"ladder1": "лесенка, задержка в период", "ladder0": "лесенка без задержки", "touch": "у лучшей цены, без подбора"}
out = []


def P(s=""):
    print(s)
    out.append(s)


# ---------------------------------------------------------------- распределение Стьюдента (scipy нет)
def betainc(a, b, x):
    """Регуляризованная неполная бета-функция, цепная дробь Ленца."""
    if x <= 0 or x >= 1:
        return float(x >= 1)
    if x > (a + 1) / (a + b + 2):
        return 1.0 - betainc(b, a, 1 - x)
    front = math.exp(math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b) + a * math.log(x) + b * math.log1p(-x)) / a
    f, c, d = 1.0, 1.0, 0.0
    for i in range(500):
        m = i // 2
        if i == 0:
            num = 1.0
        elif i % 2 == 0:
            num = m * (b - m) * x / ((a + 2 * m - 1) * (a + 2 * m))
        else:
            num = -(a + m) * (a + b + m) * x / ((a + 2 * m) * (a + 2 * m + 1))
        d = 1.0 / (1.0 + num * d)
        c = 1.0 + num / c
        f *= c * d
        if abs(1.0 - c * d) < 1e-14:
            break
    return front * (f - 1.0)


def t_p2(t, nu):
    """Двустороннее p."""
    return betainc(nu / 2, 0.5, nu / (nu + t * t))


def t_q(p, nu):
    """Квантиль уровня p > 0,5."""
    lo, hi = 0.0, 1e4
    for _ in range(100):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if 1 - t_p2(mid, nu) / 2 < p else (lo, mid)
    return (lo + hi) / 2


# ---------------------------------------------------------------- оценки по окнам
def boot_idx(n):
    """Номера окон для кругового блочного бутстрапа. Зерно постоянное, поэтому выборки у всех строк отчёта общие."""
    start = np.random.default_rng(20140701).integers(0, n, size=(NB, math.ceil(n / BLOCK)))
    return ((start[:, :, None] + np.arange(BLOCK)) % n).reshape(NB, -1)[:, :n]


def estimate(x):
    """Среднее, интервал Стьюдента, блочный бутстрап и наименьший эффект, заметный с вероятностью 80%."""
    n = len(x)
    m, se = float(x.mean()), float(x.std(ddof=1)) / math.sqrt(n)
    h = t_q(0.975, n - 1) * se
    lo, hi = np.quantile(x[boot_idx(n)].mean(1), [0.025, 0.975])
    return dict(n=n, mean=m, se=se, lo=m - h, hi=m + h, p=t_p2(m / se, n - 1) if se > 0 else float(m == 0),
                boot_lo=float(lo), boot_hi=float(hi), mde80=(t_q(0.975, n - 1) + t_q(0.8, n - 1)) * se)


def ratio(num, den):
    """Σnum/Σden и блочный бутстрап по окнам: показатель на лот."""
    if den.sum() <= 0:
        return dict(value=None, boot_lo=None, boot_hi=None)
    idx = boot_idx(len(num))
    d = den[idx].sum(1)
    lo, hi = np.quantile(num[idx].sum(1)[d > 0] / d[d > 0], [0.025, 0.975])
    return dict(value=float(num.sum() / den.sum()), boot_lo=float(lo), boot_hi=float(hi))


def seed_share(pnl):
    """Доля разброса от зёрен. pnl — зёрна × окна; зёрна вложены в окна, модель со случайными эффектами."""
    Z = pnl.shape[0]
    noise = float(pnl.var(0, ddof=1).mean())                    # разброс между зёрнами внутри окна
    means = float(pnl.mean(0).var(ddof=1))                      # разброс средних по окнам, в нём остался noise/Z
    market = max(means - noise / Z, 0.0)
    by_seed = pnl.mean(1)                                       # средняя прибыль за весь день при каждом зерне
    return dict(sd_seed=math.sqrt(noise), sd_window=math.sqrt(market),
                share_one_run=noise / (noise + market) if noise + market > 0 else 0.0,
                share_after_mean=min(noise / Z / means, 1.0) if means > 0 else 0.0,
                day_mean_min=float(by_seed.min()), day_mean_max=float(by_seed.max()), day_mean_sd=float(by_seed.std(ddof=1)))


# ---------------------------------------------------------------- чтение
def load(stage, nkey):
    """Ключ без зерна и окна -> {столбец: массив зёрна × окна}. Повторы и неполные расчёты — ошибка."""
    groups, names = {}, None
    for f in sorted(glob.glob(os.path.join(DIR, f"rts_{stage}_w*.csv"))):
        text = open(f).read()
        rows = list(csv.reader(io.StringIO(text[:text.rfind("\n") + 1])))      # оборванная последняя строка не нужна
        if not rows:
            continue
        names = rows[0]
        for r in rows[1:]:
            cell = groups.setdefault(tuple(r[:nkey - 2]), {})
            assert (int(r[nkey - 2]), int(r[nkey - 1])) not in cell, f"{f}: повтор строки {r[:nkey]}"
            cell[int(r[nkey - 2]), int(r[nkey - 1])] = [float(v) for v in r[nkey:]]
    res = {}
    for key, cell in groups.items():
        Z, M = (max(k[i] for k in cell) for i in (0, 1))
        assert len(cell) == Z * M, f"{stage} {key}: строк {len(cell)}, а нужно {Z}×{M}; закончите этап"
        a = np.array([[cell[z, m] for m in range(1, M + 1)] for z in range(1, Z + 1)])
        assert np.isfinite(a).all()
        res[key] = {c: a[:, :, j] for j, c in enumerate(names[nkey:])}
    return res


def w(tab, col):
    """Столбец по окнам, усреднённый по зёрнам."""
    return tab[col].mean(0)


def cfg_name(v):
    s = f"dt={v['dt']:g} H={v['H']} B={v['B']}, " + ("заявки живут" if v["persist"] else "заявки на один период")
    return s + ("" if v["conditional"] else ", окна без отбора") + (", с рыночными ордерами" if v["allow_mo"] else "")


# Настройки VAL_CFGS из exp_rts.jl: номер -> (dt, H, B, persist, conditional, allow_mo)
FIELDS = ("dt", "H", "B", "persist", "conditional", "allow_mo")
CFGS = {i: dict(zip(FIELDS, v + (True, False)[len(v) - 4:])) for i, v in {
    1: (2, 2, 5, True), 2: (2, 2, 5, False), 3: (2, 2, 8, True), 4: (2, 2, 8, False), 5: (2, 3, 3, True), 6: (2, 3, 3, False),
    7: (5, 2, 5, True), 8: (5, 2, 5, False), 9: (5, 2, 8, True), 10: (5, 2, 8, False), 11: (5, 3, 3, True), 12: (5, 3, 3, False),
    13: (1, 2, 5, True), 14: (1, 3, 3, True), 15: (5, 2, 3, True), 16: (5, 2, 12, True), 20: (10, 2, 12, True),
    21: (10, 2, 20, True), 22: (5, 3, 4, True), 23: (5, 3, 5, True), 24: (5, 2, 12, False), 25: (5, 2, 12, True, False),
    26: (5, 2, 12, True, True, True)}.items()}
CI = "{mean:9.2f} [{lo:8.2f}; {hi:8.2f}]"
BOOT = "[{boot_lo:8.2f}; {boot_hi:8.2f}]"


# ---------------------------------------------------------------- разделы отчёта
def section_val(val, frozen):
    P("1. КАЛИБРОВКА: ВЫБОР НАСТРОЙКИ (Vmax=5, комиссия 3, пул 10:00–12:00, окна 12:00–14:00)")
    some = next(iter(val.values()))["pnl"]
    P(f"   Окон {some.shape[1]}, зёрен {some.shape[0]}. Прибыль — пункты на окно, интервал Стьюдента по окнам.")
    P("   «Зёрна» — наименьшее и наибольшее среднее за все окна, которое дало бы одно зерно. «С заявкой» — доля решений, подавших заявку.")
    res = {}
    for i in CFGS:
        t = val[(str(i),)]
        res[i] = dict(cfg=CFGS[i], pnl=estimate(w(t, "pnl")), vol=float(t["vol"].mean()), posted=float(t["posted"].mean()),
                      post_share=float(t["post_decisions"].sum() / t["decisions"].sum()),
                      late=float(t["late"].sum() / t["decisions"].sum()), tau_mean=float(t["tau_mean"].mean()),
                      tau_max=float(t["tau_max"].max()), seeds=seed_share(t["pnl"]))
    for i in sorted(res, key=lambda i: -res[i]["pnl"]["mean"]):
        r = res[i]
        mark = "  <- выбрана" if i == frozen["main"]["id"] else "  <- прежняя" if i == frozen["old"]["id"] else ""
        P(f"   {i:2d}  {CI.format(**r['pnl'])}  зёрна {r['seeds']['day_mean_min']:8.1f}…{r['seeds']['day_mean_max']:8.1f}  "
          f"объём {r['vol']:6.1f}  с заявкой {100 * r['post_share']:5.1f}%  опоздало {100 * r['late']:4.1f}%  {cfg_name(CFGS[i])}{mark}")
    P(f"   Среднее выбранной настройки завышено отбором из {len(res)}: оценкой её качества служит только проверочная часть.")
    P()

    P("2. ЧИСЛО ВЕТВЕЙ B: остальное в группе одинаково")
    groups = {}
    for i, v in CFGS.items():
        groups.setdefault(tuple(v[k] for k in FIELDS if k != "B"), []).append(i)
    for ids in groups.values():
        if len(ids) < 2:
            continue
        ids.sort(key=lambda i: CFGS[i]["B"])
        P("   " + cfg_name(CFGS[ids[0]]).replace(f" B={CFGS[ids[0]]['B']}", ""))
        for i in ids:
            r = res[i]
            per_lot = r["pnl"]["mean"] / r["vol"] if r["vol"] > 0 else 0.0
            P(f"     B={CFGS[i]['B']:2d}: прибыль {CI.format(**r['pnl'])}  на лот объёма {per_lot:7.2f}  объём {r['vol']:6.1f}  подано {r['posted']:7.1f}  "
              f"с заявкой {100 * r['post_share']:5.1f}%")
    P()
    return res


def decomposition(t, c):
    """Слагаемые прибыли по окнам. Сумма равна pnl: «дальше» — движение цены после 10-й секунды — получено остатком."""
    e0, e10, close, fee = w(t, "edge0"), w(t, "edge10"), w(t, "close_cost"), c * w(t, "vol")
    return {"выгода к середине в момент сделки": e0, "движение цены за 10 с": e10 - e0,
            "движение цены дальше": w(t, "pnl") + fee + close - e10, "закрытие остатка": -close, "комиссия": -fee}


def check_final(fin, frozen):
    """Полнота по замороженному плану: 12 запусков (объём, комиссия, режим отмен), у модели все зёрна, у лесенок одно."""
    models = {f"cfg{frozen[k]['id']}" for k in ("main", "old")}
    need = 12 * (len(models) + len(TEXT))
    assert len(fin) == need, f"final: наборов {len(fin)} из {need}; закончите этап"
    for key, t in fin.items():
        shape = (frozen["final_seeds"] if key[0] in models else 1, frozen["final_windows"])
        assert t["pnl"].shape == shape, f"final {key}: зёрен и окон {t['pnl'].shape}, а нужно {shape}; закончите этап"


def section_final(fin, frozen):
    main, old = f"cfg{frozen['main']['id']}", f"cfg{frozen['old']['id']}"
    models = [main] if main == old else [main, old]
    text = dict(TEXT)
    text[old] = "модель, прежняя настройка"
    text[main] = "модель, выбранная настройка" + (" (она же прежняя)" if main == old else "")
    keys = sorted({k[1:] for k in fin}, key=lambda k: ((float(k[0]), float(k[1]), k[2]) != MAIN, float(k[0]), -float(k[1]), k[2] != "prop"))
    Z, M = fin[(main,) + keys[0]]["pnl"].shape
    P(f"3. {frozen['final_part']}: окон {M}, зёрен {Z}")
    P("   Выбрана: " + cfg_name(frozen["main"]) + f"; прежняя: {cfg_name(frozen['old'])}")
    P(f"   Прибыль — пункты на окно: среднее [Стьюдент 95%], затем блочный бутстрап (блок {BLOCK} окна). Без торговли прибыль 0.")
    P("   «Заметный эффект» — наименьшее отличие от нуля, которое такая проверка обнаружила бы с вероятностью 80%: (t0,975 + t0,8)·s/√n.")
    res = {}
    for k in keys:
        V, c, cx = float(k[0]), float(k[1]), k[2]
        P(f"\n   Vmax={V:g}, комиссия {c:g}, отмены {'пропорционально' if cx == 'prop' else 'с конца очереди'}"
          + ("   <- ГЛАВНЫЙ ЗАПУСК" if (V, c, cx) == MAIN else ""))
        run = res["|".join(k)] = {}
        for name in models + list(TEXT):
            t = fin[(name,) + k]
            r = run[name] = dict(pnl=estimate(w(t, "pnl")), vol=float(t["vol"].mean()), s_close=float(t["S_close"].mean()),
                                 late=float(t["late"].sum() / t["decisions"].sum()),
                                 post_share=float(t["post_decisions"].sum() / t["decisions"].sum()))
            r["parts"] = {a: dict(window=estimate(x), lot=ratio(x, w(t, "fills"))) for a, x in decomposition(t, c).items()}
            r["edge0_lot"], r["edge10_lot"] = (ratio(w(t, e), w(t, "fills")) for e in ("edge0", "edge10"))
            if name in models:
                r["seeds"] = seed_share(t["pnl"])
                r["minus"] = {b: estimate(w(t, "pnl") - w(fin[(b,) + k], "pnl")) for b in TEXT}
                if name == main != old:
                    r["minus"][old] = estimate(w(t, "pnl") - w(fin[(old,) + k], "pnl"))
            P(f"     {text[name]:46s} {CI.format(**r['pnl'])} {BOOT.format(**r['pnl'])}  p={r['pnl']['p']:.3f}  объём {r['vol']:6.1f}"
              f"  заметный эффект {r['pnl']['mde80']:7.2f}" + (f"  опоздало {100 * r['late']:.2f}%" if r["late"] > 0 else ""))
        for name in models:
            for b, x in run[name]["minus"].items():
                P(f"       {text[name]} минус «{text[b]}»: {CI.format(**x)} {BOOT.format(**x)}  p={x['p']:.3f}  заметный эффект {x['mde80']:7.2f}")
    P("\n   p — двусторонний критерий Стьюдента без поправки на число сравнений.\n")

    P("4. ИЗ ЧЕГО СКЛАДЫВАЕТСЯ ПРИБЫЛЬ (пункты на окно и на исполненный лот; сумма слагаемых равна прибыли)")
    if frozen["main"]["allow_mo"]:
        P("   У выбранной настройки издержки собственных рыночных ордеров входят в «движение цены дальше».")
    for k in keys:
        P(f"   Vmax={float(k[0]):g}, комиссия {float(k[1]):g}, отмены {'пропорционально' if k[2] == 'prop' else 'с конца очереди'}")
        for name in models + list(TEXT):
            r = res["|".join(k)][name]
            P(f"     {text[name]}: исполнено с выгодой к середине на лот " + ", через 10 с ".join(
                "нет сделок" if e["value"] is None else "{value:.2f} [{boot_lo:.2f}; {boot_hi:.2f}]".format(**e) for e in (r["edge0_lot"], r["edge10_lot"])))
            for a, x in r["parts"].items():
                lot = "" if x["lot"]["value"] is None else f"   на лот {x['lot']['value']:7.2f}"
                P(f"        {a:36s} {CI.format(**x['window'])}{lot}")
    P()

    P("5. СЛУЧАЙНОСТЬ СЦЕНАРИЕВ: одно и то же окно при разных зёрнах")
    P("   Доля разброса прибыли одного прогона, которую дают зёрна; она же после усреднения по зёрнам; средняя прибыль за день при отдельных зёрнах.")
    for k in keys:
        for name in models:
            s = res["|".join(k)][name]["seeds"]
            P(f"   Vmax={float(k[0]):<3g} c={float(k[1]):g} {k[2]:4s} {text[name]:46s} {100 * s['share_one_run']:4.0f}%  -> {100 * s['share_after_mean']:4.0f}%"
              f"   от {s['day_mean_min']:8.2f} до {s['day_mean_max']:8.2f}, ст. откл. {s['day_mean_sd']:7.2f}")
    return dict(models=dict(main=main, old=old), windows=M, seeds=Z, runs=res)


def main():
    frozen = tomllib.load(open(os.path.join(DIR, "rts_frozen.toml"), "rb"))
    for f in (frozen["main"], frozen["old"]):
        assert all(CFGS[f["id"]][k] == f[k] for k in FIELDS), "CFGS не совпадает с exp_rts.jl"
    P("Опыт на RTS, 1 июля 2014 года, раздел А плана: повтор прежнего расчёта исправленным кодом.")
    P("Проверочная часть уже читалась 7 ноября, поэтому это не новая независимая проверка.\n")
    fin = load("final", 6)
    if fin:
        check_final(fin, frozen)
        P(f"ГЛАВНОЕ ЧИСЛО ({frozen['final_part']}; Vmax=5, комиссия 3, отмены пропорционально), пункты на окно:")
        main_id, old_id = frozen["main"]["id"], frozen["old"]["id"]
        rows = [(main_id, "выбранная настройка"), (old_id, "прежняя настройка")]
        for i, name in rows if main_id != old_id else [(main_id, "выбрана прежняя")]:
            e = estimate(w(fin[(f"cfg{i}", "5.0", "3.0", "prop")], "pnl"))
            P(f"   {name:20s} {CI.format(**e)}  бутстрап {BOOT.format(**e)}  p={e['p']:.3f}  заметный эффект {e['mde80']:.2f}")
        P()
    for g in frozen["ladder"]:
        g["smax"] = str(g["smax"])          # бывает бесконечность, в JSON такого числа нет
    res = dict(block=BLOCK, bootstrap=NB, frozen=frozen, val=section_val(load("val", 3), frozen))
    if fin:
        res["final"] = section_final(fin, frozen)
    else:
        P("Проверочная часть ещё не посчитана.")
    with open(os.path.join(DIR, "rts_summary.txt"), "w") as f:
        f.write("\n".join(out) + "\n")
    with open(os.path.join(DIR, "rts_summary.json"), "w") as f:
        json.dump(res, f, ensure_ascii=False, indent=1, allow_nan=False)


if __name__ == "__main__":
    main()
