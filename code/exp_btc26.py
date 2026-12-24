#!/usr/bin/env python3
"""Статистика проверки на BTC 2026 года (раздел Г плана). Прогонов не делает.

    python3 -I exp_btc26.py final     проверочный день 1 декабря: btc_final_w*.csv -> btc_final_stats.txt и .json
    python3 -I exp_btc26.py dev       отладочные прогоны на 1 ноября: то же по btc_dev_w*.csv, выводов по ним не делать

Файлы читаются и пишутся в results/btc26 (или в папке из BTC_RES). Чтение прогонов, проверка их полноты, критерии, бутстрап и
разделы о прибыли и выгоде исполнения — из exp_btc.py. Правила те же, что для BTC 2020 года, и записаны до чтения проверочного дня:
  * единица наблюдения — окно 5 минут; прибыль модели на окне сначала усредняется по зёрнам сценариев;
  * гипотезы Г1–Г3 повторяют В1–В3: направленные, p двустороннее, при неверном знаке 1; поправка Холма на три, уровень 0,05;
  * Г2: соперник — лесенка с main=1 из btc_ladder_selected.csv, лучшая на 1 ноября из обеих задержек;
  * Г3: на каждом окне берётся Σ объём·(выгода через 10 с − выгода в момент сделки), проверяется, что среднее меньше нуля;
  * блочный бутстрап: круговой, блок 12 окон (час), рядом блок 4 окна.

Единицы: цена — доллары × 2, шаг сетки 5 долларов = 10 единиц; лот — 100 долларов; прибыль — единицы × лоты.
В долларах прибыль окна ≈ pnl · 100 / mid, как и для 2020 года: контракт обратный, единица цены сокращается.
"""
import importlib.util
import json
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("exp_btc", os.path.join(HERE, "exp_btc.py"))
E = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(E)

E.RES = os.environ.get("BTC_RES") or os.path.join(HERE, "..", "results", "btc26")
E.SEED = 20261201
PER_DOLLAR = 2                                       # единиц цены в долларе
TARIFF = {"пассивная": 0.0002, "рыночная": 0.00055}  # опубликованный тариф Bybit из плана; обе величины — плата
HALF_STEP = 5.0                                      # полшага сетки, единицы цены
P, J, ALPHA = E.P, E.J, E.ALPHA


def sec_hypotheses(d, rival, rival_name, train_mean, usd, stage):
    x, y = d.mean(E.model(), "pnl"), d.mean(rival, "pnl")
    drift = d.mean(E.model(), "edge10") - d.mean(E.model(), "edge0")
    tests = [("Г1", "прибыль модели на окно больше нуля", x, E.directional(x, 1)),
             ("Г2", "прибыль модели больше, чем у подобранной лесенки", x - y, E.directional(x - y, 1)),
             ("Г3", "через 10 с выгода исполнения меньше, чем в момент сделки", drift, E.directional(drift, -1))]
    adj = E.holm([t[3] for t in tests])
    P(f"\n3. Гипотезы, поправка Холма на три, уровень {ALPHA}")
    P(f"  соперник в Г2: {rival_name}; на 1 ноября его средняя прибыль {float(train_mean):.1f} на окно")
    if y.mean() < 0:
        P("  соперник убыточен, поэтому Г2 сама по себе не означает прибыльности модели: отказ от торговли даёт ноль")
    J["hypotheses"], J["mde"] = {}, {}
    for (h, text, z, p), a in zip(tests, adj):
        s, b = E.tstat(z), E.boot_mean(z, E.BLOCKS[0])
        P(f"  {h}. {text}: p={E.pf(p)}, с поправкой {E.pf(a)} — {'подтверждена' if a < ALPHA else 'не подтверждена'}")
        P(f"      {'среднее' if h == 'Г1' else 'разность'} на окно: {s['mean']:.4g} [{s['lo']:.4g}; {s['hi']:.4g}], "
          f"блочный [{b[0]:.4g}; {b[1]:.4g}], двустороннее p={E.pf(s['p'])}")
        J["hypotheses"][h] = dict(p=p, holm=a, confirmed=a < ALPHA, **{k: s[k] for k in ("n", "mean", "sd", "lo", "hi")}, boot=b)
    P("  К Г3: середина берётся по сетке 5 долларов. На 1 ноября падение выгоды у котировки у лучшей цены от этого не завышалось:")
    P("  по настоящей середине оно было даже больше (btc26/describe_2026-11-01.txt, «Искажения от сетки»).")

    P("\n4. Наименьший эффект, который проверка замечает с вероятностью 80%, на окно")
    for h, _, z, _ in tests[:2]:
        s = E.tstat(z)
        if s["sd"] == 0:
            P(f"  {h}: разброса нет")
            continue
        e = {a: E.mde(s["sd"], s["n"], a) for a in (ALPHA, ALPHA / 3)}
        P(f"  {h}: {e[ALPHA]:.1f} единицы ({e[ALPHA] * usd.mean():.4f} доллара) без поправки, {e[ALPHA / 3]:.1f} "
          f"({e[ALPHA / 3] * usd.mean():.4f}) на самом строгом шаге Холма; ст. отклонение по окнам {s['sd']:.1f}")
        J["mde"][h] = dict(plain=e[ALPHA], holm=e[ALPHA / 3], sd=s["sd"], n=s["n"], usd=float(usd.mean()))
    if stage == "final":
        ok = J["hypotheses"]["Г1"]["confirmed"] and J["hypotheses"]["Г2"]["confirmed"]
        P("\n  ВЫВОД: " + ("преимущество обнаружено (Г1 и Г2 после поправки)" if ok else
                         "преимущество не обнаружено; это не доказательство его отсутствия, см. наименьший заметный эффект"))
        J["edge_found"] = ok


def sec_activity(d):
    """Торгует ли модель вообще и сколько в её прибыли случайности сценариев."""
    P("\n5. Активность модели, средние на окно")
    J["activity"] = {}
    for cx, name in (("prop", "отмены пропорционально"), ("back", "отмены с конца очереди")):
        k = E.model(cx=cx)
        if k not in d.rows:
            continue
        r = {c: float(d.mean(k, c).mean()) for c in ("asked", "decisions", "posted", "rejected", "fills", "S_close")}
        r["idle"] = float((d.mean(k, "fills") == 0).mean())
        Z = d.get(k, "pnl")
        noise = float(Z.var(0, ddof=1).mean()) if len(Z) > 1 else 0.0
        total = noise + max(float(Z.mean(0).var(ddof=1)) - noise / len(Z), 0.0)
        r["seed_noise_share"] = noise / total if total > 0 else 0.0
        P(f"  {name}: решений с заявками {100 * r['asked'] / r['decisions']:.1f}% из {r['decisions']:.0f}; подано {r['posted']:.1f} лота, "
          f"отклонено заявок {r['rejected']:.2f}, исполнено {r['fills']:.2f}, закрыто в конце {r['S_close']:.2f} лота")
        P(f"    окон, где не исполнено ничего ни при одном зерне, {100 * r['idle']:.1f}%; доля разброса прибыли одного прогона от случайности "
          f"сценариев {100 * r['seed_noise_share']:.0f}%; средние по зёрнам от {Z.mean(1).min():.1f} до {Z.mean(1).max():.1f}")
        J["activity"][cx] = r


def sec_rebate(d, strat, mid, usd):
    fee = 1e4 * TARIFF["пассивная"]
    P("\n7. Доплата за пассивную сделку, при которой прибыль равна нулю (решения не меняются); отрицательная — запас прибыли")
    P("  Прибыль линейна: pnl0 + доплата·исполнено − c_t·закрыто. В базисных пунктах цены; блочный интервал.")
    P(f"  Опубликованный тариф доплаты не даёт: пассивная сделка стоит {fee:.1f} базисного пункта, рыночная {1e4 * TARIFF['рыночная']:.1f}.")
    P("  «Не хватает» — доплата плюс эта плата: на столько базисных пунктов тариф должен быть лучше опубликованного.")
    J["rebate"] = {}
    for name, k in strat:
        f, S, x = d.mean(k, "fills"), d.mean(k, "S_close"), d.mean(k, "pnl")
        if f.sum() == 0:
            continue
        P(f"  {name}")
        J["rebate"][name] = {}
        for label, ct in (("закрытие без комиссии", 0.0), ("закрытие по опубликованному тарифу", TARIFF["рыночная"])):
            bp = E.boot_ratio(-100 * (x - ct * mid * S) * usd, f)
            P(f"    {label}: {E.ci(bp, '{:.3f}')}; не хватает {bp[0] + fee:.3f}")
            J["rebate"][name][label] = dict(bp=bp, short_of_published=bp[0] + fee)


def sec_tariff(d, strat, mid, usd):
    P("\n8. Те же решения при опубликованном тарифе (решения приняты при нулевой комиссии), доллары на окно, интервал Стьюдента")
    J["tariff"] = {}
    for name, k in strat:
        f, S = d.mean(k, "fills"), d.mean(k, "S_close")
        s = E.tstat((d.mean(k, "pnl") - mid * (TARIFF["пассивная"] * f + TARIFF["рыночная"] * S)) * usd)
        P(f"  {name}: {s['mean']:.4f} [{s['lo']:.4f}; {s['hi']:.4f}]; исполнено {f.mean():.2f}, закрыто {S.mean():.2f} лота")
        J["tariff"][name] = {**s, "fills": float(f.mean()), "close": float(S.mean())}


def sec_close(d, strat):
    P("\n9. РАЗВЕДОЧНЫЙ расчёт: закрытие по настоящей лучшей цене. Симулятор закрывает позицию по краю сетки, это в среднем на полшага")
    P(f"  ({HALF_STEP:g} единиц на лот) хуже. Прибыль на окно с поправкой {HALF_STEP:g}·закрыто, единицы × лоты, интервал Стьюдента:")
    J["close_corrected"] = {}
    for name, k in strat:
        if d.mean(k, "S_close").sum() == 0:
            continue
        s = E.tstat(d.mean(k, "pnl") + HALF_STEP * d.mean(k, "S_close"))
        P(f"  {name}: {s['mean']:.1f} [{s['lo']:.1f}; {s['hi']:.1f}]")
        J["close_corrected"][name] = s


def main(stage):
    d, sel = E.Data(stage), E.ladders()
    mid = d.mean(("none", 0, "prop", "zero"), "mid")
    usd = 100.0 / mid                       # единица прибыли в долларах
    if stage == "final":
        P("BTCUSD, 1 декабря 2026 — проверочный день. Лот 100 долларов, Vmax = 3 лота, шаг сетки 5 долларов, окна по 5 минут.")
    else:
        P("ОТЛАДКА НА ОБУЧАЮЩЕМ ДНЕ 1 ноября, немногие окна. Проверяется только работа программы, выводов по числам не делать.")
    P(f"Цена {mid.min() / PER_DOLLAR:.0f}–{mid.max() / PER_DOLLAR:.0f} долларов; единица цены {1 / PER_DOLLAR} доллара; "
      f"базисный пункт = {mid.mean() / 1e4:.1f} единицы, шаг сетки = {10 / (mid.mean() / 1e4):.2f} базисного пункта.")
    P("Заявка стоит на краю укрупнённой цены: место в очереди, а с ним и прибыль модели и лесенок завышены (план, раздел Г, п. 3);")
    P("закрытие позиции идёт по краю сетки, это прибыль занижает (раздел 9).")
    strat, rival, rival_name, train_mean = E.strategies(d, sel)
    strat = [(n.replace("В2", "Г2"), k) for n, k in strat]
    E.sec_quality(d)
    E.sec_profit(d, strat, usd)
    sec_hypotheses(d, rival, rival_name, train_mean, usd, stage)
    sec_activity(d)
    E.sec_edge(d, strat, usd)
    sec_rebate(d, strat, mid, usd)
    sec_tariff(d, strat, mid, usd)
    sec_close(d, strat)
    with open(os.path.join(E.RES, f"btc_{stage}_stats.txt"), "w") as h:
        h.write("\n".join(E._out) + "\n")
    with open(os.path.join(E.RES, f"btc_{stage}_stats.json"), "w") as h:
        json.dump(J, h, ensure_ascii=False, indent=1, default=float)


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("dev", "final"):
        sys.exit("использование: exp_btc26.py dev | final")
    main(sys.argv[1])
