#!/usr/bin/env python3
"""Статистика независимой проверки на BTC (раздел В плана проверки). Прогонов не делает.

    python3 exp_btc.py final     проверочный день: results/btc_final_w*.csv -> btc_final_stats.txt и .json
    python3 exp_btc.py dev       отладочные прогоны на 21 октября: то же по btc_dev_w*.csv, выводов по ним не делать

Пока не готовы все прогоны из списка btc_<этап>_runs.csv, статистика не считается: иначе результат можно увидеть раньше времени.

Правила записаны до чтения проверочного дня:
  * единица наблюдения — окно 5 минут; прибыль модели на окне сначала усредняется по зёрнам сценариев;
  * гипотезы В1–В4 направленные, но p берётся двустороннее, а при неверном знаке равно 1. Это строже одностороннего и
    согласуется с 95% интервалами. Поправка Холма — на все четыре, уровень 0,05;
  * В2: соперник — лесенка с main=1 из btc_ladder_selected.csv, лучшая на 21 октября из обеих задержек;
  * В3: на каждом окне берётся Σ объём·(выгода через 10 с − выгода в момент сделки), проверяется, что среднее меньше нуля;
  * В4 состоит из двух утверждений (доля решений с заявками и объём торговли), верна, только если верны оба: p — большее из двух.
    Каждое проверяется наклоном величины по log2 B, посчитанным на каждом окне;
  * блочный бутстрап: круговой, блок 12 окон (час), рядом блок 4 окна, как на RTS.

Единицы: цена — доллары × 20, шаг цены 0,5 доллара = 10 единиц; лот — 100 долларов; прибыль — единицы × лоты.
В долларах прибыль окна ≈ pnl · 100 / mid, где mid — середина в начале окна в тех же единицах (контракт обратный, точная прибыль
в биткоинах; внутри 5 минут разница второго порядка). Базисный пункт цены на лот = mid / 10000 единиц = 1 цент на лот.
"""
import csv
import glob
import json
import math
import os
import sys

import numpy as np

RES = os.environ.get("BTC_RES") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "results")
SEED, NB = 20201022, 20000
BLOCKS = (12, 4)
B_MAIN = 12
ALPHA = 0.05
TARIFF = {"пассивная": -0.00025, "рыночная": 0.00075}     # типичный тариф того времени, источник не найден
TARIFF_NOTE = "пассивная -0,025%, рыночная 0,075% — типичный тариф того времени, источник не найден"

_out, J = [], {}


def P(s=""):
    print(s)
    _out.append(s)


def pf(p):
    return "<0.0001" if p < 1e-4 else f"{p:.4f}"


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
    return betainc(nu / 2, 0.5, nu / (nu + t * t))


def t_q(p, nu):
    """Квантиль p > 0,5."""
    lo, hi = 0.0, 1e3
    for _ in range(100):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if 1 - t_p2(mid, nu) / 2 < p else (lo, mid)
    return (lo + hi) / 2


def power(delta, sd, n, alpha):
    """Мощность двустороннего критерия Стьюдента: интеграл нецентрального распределения по s = sqrt(chi2/nu)."""
    nu, tc, ncp = n - 1, t_q(1 - alpha / 2, n - 1), delta * math.sqrt(n) / sd
    s = np.linspace(max(1e-9, 1 - 12 / math.sqrt(2 * nu)), 1 + 12 / math.sqrt(2 * nu), 2001)
    dens = np.exp(math.log(2) + nu / 2 * math.log(nu / 2) - math.lgamma(nu / 2) + (nu - 1) * np.log(s) - nu * s * s / 2)
    phi = np.array([0.5 * math.erfc((tc * x - ncp) / math.sqrt(2)) + 0.5 * math.erfc((tc * x + ncp) / math.sqrt(2)) for x in s])
    return float(np.trapezoid(dens * phi, s))


def mde(sd, n, alpha=ALPHA, target=0.8):
    """Наименьший средний эффект, который критерий замечает с вероятностью target."""
    lo, hi = 0.0, 20 * sd / math.sqrt(n)
    for _ in range(40):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if power(mid, sd, n, alpha) < target else (lo, mid)
    return (lo + hi) / 2


# ---------------------------------------------------------------- оценки
def tstat(x):
    """Среднее, 95% интервал Стьюдента и двустороннее p."""
    n, m, sd = len(x), float(np.mean(x)), float(np.std(x, ddof=1))
    if sd == 0:
        return dict(n=n, mean=m, sd=0.0, lo=m, hi=m, p=1.0)
    se = sd / math.sqrt(n)
    h = t_q(0.975, n - 1) * se
    return dict(n=n, mean=m, sd=sd, lo=m - h, hi=m + h, p=t_p2(m / se, n - 1))


def directional(x, sign):
    """p для утверждения «среднее имеет знак sign»: двустороннее, при неверном знаке 1."""
    s = tstat(x)
    return s["p"] if s["mean"] * sign > 0 else 1.0


def holm(p):
    adj, cur = [0.0] * len(p), 0.0
    for r, i in enumerate(sorted(range(len(p)), key=lambda i: p[i])):
        cur = max(cur, min(1.0, (len(p) - r) * p[i]))
        adj[i] = cur
    return adj


_idx = {}


def boot_idx(n, block):
    if (n, block) not in _idx:
        st = np.random.default_rng(SEED).integers(0, n, size=(NB, math.ceil(n / block)))
        _idx[n, block] = ((st[:, :, None] + np.arange(block)) % n).reshape(NB, -1)[:, :n]
    return _idx[n, block]


def block_len(n, block):
    return max(1, min(block, n // 4))       # в отладке окон мало, блок короче


def boot_mean(x, block):
    return [float(v) for v in np.quantile(x[boot_idx(len(x), block_len(len(x), block))].mean(1), [0.025, 0.975])]


def boot_ratio(num, den, block=BLOCKS[0]):
    """Отношение сумм и его блочный интервал; None, если знаменатель нулевой."""
    if den.sum() <= 0:
        return None
    idx = boot_idx(len(num), block_len(len(num), block))
    d = den[idx].sum(1)
    ok = d > 0
    lo, hi = np.quantile(num[idx].sum(1)[ok] / d[ok], [0.025, 0.975])
    return float(num.sum() / den.sum()), float(lo), float(hi)


def lag1(x):
    y = x - x.mean()
    return float((y[:-1] * y[1:]).sum() / (y * y).sum()) if y.any() else 0.0


def ci(s, fmt="{:.1f}"):
    return "нет сделок" if s is None else (fmt + " [" + fmt + "; " + fmt + "]").format(*s)


# ---------------------------------------------------------------- данные
class Data:
    """Прогоны по ключу (стратегия, B, отмены, тариф): массив столбца зерно × окно."""

    def __init__(self, stage):
        rows, files = {}, sorted(glob.glob(os.path.join(RES, f"btc_{stage}_w*.csv")))
        for f in files:
            with open(f, newline="") as h:
                for r in csv.DictReader(h):
                    if not r["deep"]:       # строка оборвана, прогон пересчитан в другом файле или не посчитан
                        continue
                    key = (r["strat"], int(r["B"]), r["cx"], r["tariff"])
                    cell = (int(r["seed"]), int(r["win"]))
                    if cell in rows.setdefault(key, {}):
                        sys.exit(f"повтор прогона {key} {cell}")
                    rows[key][cell] = {k: float(v) for k, v in r.items() if k not in ("strat", "B", "cx", "tariff", "seed", "win")}
        if not rows:
            sys.exit(f"нет файлов btc_{stage}_w*.csv в {RES}")
        self.files = len(files)
        self.wins = sorted({w for cells in rows.values() for _, w in cells})
        self.rows = rows
        self.seeds = {k: sorted({s for s, _ in cells}) for k, cells in rows.items()}
        self.check_complete(stage)

    def check_complete(self, stage):
        """Сверка со списком прогонов, который пишет exp_btc.jl: по части зёрен или вариантов статистика не считается."""
        path = os.path.join(RES, f"btc_{stage}_runs.csv")
        if not os.path.exists(path):
            sys.exit(f"нет списка прогонов {path}")
        need = {}
        with open(path, newline="") as h:
            for r in csv.DictReader(h):
                need[r["strat"], int(r["B"]), r["cx"], r["tariff"], int(r["seed"])] = int(r["windows"])
        have = {}
        for k, cells in self.rows.items():
            for s, _ in cells:
                have[k + (s,)] = have.get(k + (s,), 0) + 1
        miss = sum(max(n - have.get(k, 0), 0) for k, n in need.items())
        if miss:
            sys.exit(f"не хватает прогонов окон: {miss} из {sum(need.values())}. Досчитайте этап, прежде чем смотреть результаты.")
        if have != need or set(need.values()) != {len(self.wins)}:
            sys.exit(f"в файлах btc_{stage}_w*.csv есть прогоны не из списка {path}: уберите старые файлы и посчитайте этап заново")

    def get(self, key, col):
        c = self.rows[key]
        return np.array([[c[s, w][col] for w in self.wins] for s in self.seeds[key]])

    def mean(self, key, col):
        return self.get(key, col).mean(0)


def model(B=B_MAIN, cx="prop", tariff="zero"):
    return ("model", B, cx, tariff)


def ladders():
    with open(os.path.join(RES, "btc_ladder_selected.csv"), newline="") as h:
        return list(csv.DictReader(h))


def ladder_name(r):
    side = f"цен {r['k']}, отступ {r['off']}, предел {r['smax']}·V, " + ("живёт" if r["persist"] == "true" else "переставляется")
    return f"{side}, период {float(r['dt']):g} с, задержка {r['delay']}"


# ---------------------------------------------------------------- разделы отчёта
def sec_quality(d):
    P("\n1. Полнота и качество прогонов")
    P(f"  окон {len(d.wins)} (№ {d.wins[0]}–{d.wins[-1]} от полуночи), вариантов {len(d.rows)}, файлов {d.files}")
    worst = 0.0
    for k in d.rows:
        worst = max(worst, float(np.abs(d.get(k, "vol") - d.get(k, "fills") - d.get(k, "S_close")).max()))
    P(f"  тождество «объём = исполнения + закрытие»: наибольшее расхождение {worst:.1e} лота")
    m = [k for k in d.rows if k[0] == "model"]
    late, dec = (sum(d.get(k, c).sum() for k in m) for c in ("late", "decisions"))
    P(f"  решений модели {dec:.0f}, не успели за период {late:.0f}; наибольшее время решения {max(d.get(k, 'tau_max').max() for k in m):.2f} с")
    for k in sorted(m):
        P(f"    B={k[1]:<2} {k[2]:<4} {k[3]:<4}: зёрен {len(d.seeds[k]):2}, время решения {1000 * d.get(k, 'tau_mean').mean():6.1f} мс")
    deep, closed = sum(d.get(k, "deep").sum() for k in d.rows), sum((d.get(k, "S_close") > 0).sum() for k in d.rows)
    P(f"  закрытие сверх известной глубины стакана: {deep:.0f} из {closed} закрытий")
    J["quality"] = dict(windows=len(d.wins), late=late, decisions=dec, deep=deep, closed=int(closed), identity_error=worst)


def strategies(d, sel):
    main = next(r for r in sel if r["main"] == "1")
    out = [("модель, B=12, отмены пропорционально", model()), ("модель, B=12, отмены с конца очереди", model(cx="back"))]
    for cx, t in (("prop", "отмены пропорционально"), ("back", "отмены с конца очереди")):
        for delay in ("0", "1"):
            mark = "лесенка, соперник в В2" if delay == main["delay"] else "лесенка, другая задержка"
            out.append((f"{mark} (задержка {delay}), {t}", (f"ladder{delay}", 0, cx, "zero")))
        out.append((f"котировка у лучшей цены, {t}", ("touch", 0, cx, "zero")))
    out.append(("без торговли", ("none", 0, "prop", "zero")))
    return [(n, k) for n, k in out if k in d.rows], (f"ladder{main['delay']}", 0, "prop", "zero"), ladder_name(main), main["train_mean"]


def sec_profit(d, strat, usd):
    P("\n2. Прибыль на окно при нулевой комиссии, единицы цены × лоты; в скобках 95% интервал Стьюдента")
    J["profit"] = {}
    for name, k in strat:
        x = d.mean(k, "pnl")
        s, vol = tstat(x), d.mean(k, "vol")
        b = {f"boot{c}": boot_mean(x, c) for c in BLOCKS}
        P(f"  {name}")
        P(f"    {s['mean']:.1f} [{s['lo']:.1f}; {s['hi']:.1f}], p={pf(s['p'])}; бутстрап: " +
          ", ".join(f"блок {c} [{b[f'boot{c}'][0]:.1f}; {b[f'boot{c}'][1]:.1f}]" for c in BLOCKS) + f"; автокорреляция {lag1(x):+.2f}")
        per = boot_ratio(x * usd, vol)      # доллары на лот оборота; 1 базисный пункт на лоте 100 долларов = 1 цент
        P(f"    = {(x * usd).mean():.4f} доллара на окно, {(x * usd).sum():.2f} за день; оборот {vol.mean():.1f} лота на окно; " +
          ("сделок нет" if per is None else "на лот оборота, базисных пунктов: " + ci([100 * v for v in per], "{:.3f}")))
        J["profit"][name] = {**s, **b, "lag1": lag1(x), "usd_window": float((x * usd).mean()), "usd_day": float((x * usd).sum()),
                             "vol": float(vol.mean()), "bp_per_lot": None if per is None else [100 * v for v in per]}


def slopes(d, col):
    """Наклон величины по log2 B на каждом окне и средние по B."""
    Bs = sorted(k[1] for k in d.rows if k[0] == "model" and k[2] == "prop" and k[3] == "zero")
    Y = np.array([d.mean(model(B), col) / (d.mean(model(B), "decisions") if col == "asked" else 1.0) for B in Bs])
    x = np.log2(Bs) - np.mean(np.log2(Bs))
    return Bs, Y, (x[:, None] * Y).sum(0) / (x * x).sum()


def sec_hypotheses(d, rival, rival_name, train_mean, usd, stage):
    x, y = d.mean(model(), "pnl"), d.mean(rival, "pnl")
    drift = d.mean(model(), "edge10") - d.mean(model(), "edge0")
    Bs, share, s_share = slopes(d, "asked")
    _, vol, s_vol = slopes(d, "vol")
    tests = [("В1", "прибыль модели на окно больше нуля", x, directional(x, 1)),
             ("В2", "прибыль модели больше, чем у подобранной лесенки", x - y, directional(x - y, 1)),
             ("В3", "через 10 с выгода исполнения меньше, чем в момент сделки", drift, directional(drift, -1)),
             ("В4", "с ростом B падают доля решений с заявками и объём", None, max(directional(s_share, -1), directional(s_vol, -1)))]
    adj = holm([t[3] for t in tests])
    P(f"\n3. Гипотезы, поправка Холма на четыре, уровень {ALPHA}")
    P(f"  соперник в В2: {rival_name}; на 21 октября его средняя прибыль {float(train_mean):.0f} на окно")
    if y.mean() < 0:
        P("  соперник убыточен, поэтому В2 сама по себе не означает прибыльности модели: отказ от торговли даёт ноль")
    J["hypotheses"] = {}
    for (h, text, z, p), a in zip(tests, adj):
        P(f"  {h}. {text}: p={pf(p)}, с поправкой {pf(a)} — {'подтверждена' if a < ALPHA else 'не подтверждена'}")
        J["hypotheses"][h] = dict(p=p, holm=a, confirmed=a < ALPHA)
        for name, v in ([("разность на окно" if h != "В1" else "среднее на окно", z)] if z is not None else
                        [("наклон доли решений при удвоении B", s_share), ("наклон объёма при удвоении B", s_vol)]):
            s = tstat(v)
            b = boot_mean(v, BLOCKS[0])
            P(f"      {name}: {s['mean']:.4g} [{s['lo']:.4g}; {s['hi']:.4g}], блочный [{b[0]:.4g}; {b[1]:.4g}], p={pf(s['p'])}")
            J["hypotheses"][h][name] = {**s, "boot": b}

    P("\n4. Наименьший эффект, который проверка замечает с вероятностью 80%, на окно")
    J["mde"] = {}
    for h, z in (("В1", x), ("В2", x - y)):
        s = tstat(z)
        if s["sd"] == 0:
            P(f"  {h}: разброса нет")
            continue
        e = {a: mde(s["sd"], s["n"], a) for a in (ALPHA, ALPHA / 4)}
        P(f"  {h}: {e[ALPHA]:.1f} единицы ({e[ALPHA] * usd.mean():.4f} доллара) без поправки, {e[ALPHA / 4]:.1f} "
          f"({e[ALPHA / 4] * usd.mean():.4f}) на самом строгом шаге Холма; ст. отклонение по окнам {s['sd']:.1f}")
        J["mde"][h] = dict(plain=e[ALPHA], holm=e[ALPHA / 4], sd=s["sd"], n=s["n"], usd=float(usd.mean()))
    ok = J["hypotheses"]["В1"]["confirmed"] and J["hypotheses"]["В2"]["confirmed"]
    if stage == "final":
        P("\n  ВЫВОД: " + ("преимущество обнаружено (В1 и В2 после поправки)" if ok else
                         "преимущество не обнаружено; это не доказательство его отсутствия, см. наименьший заметный эффект"))
        J["edge_found"] = ok

    P("\n5. Ветвление B (отмены пропорционально, комиссия 0), средние на окно")
    J["branching"] = {}
    for i, B in enumerate(Bs):
        k = model(B)
        s = tstat(d.mean(k, "pnl"))
        P(f"  B={B:<2} зёрен {len(d.seeds[k]):2}: решений с заявками {100 * share[i].mean():5.1f}%, объём {vol[i].mean():7.2f} лота, "
          f"прибыль {s['mean']:8.1f} [{s['lo']:.1f}; {s['hi']:.1f}]")
        J["branching"][B] = dict(share=float(share[i].mean()), vol=float(vol[i].mean()), pnl=s)

    Z = d.get(model(), "pnl")
    if len(Z) > 1 and Z.any():
        noise = Z.var(0, ddof=1).mean()
        total = noise + max(Z.mean(0).var(ddof=1) - noise / len(Z), 0.0)
        P(f"\n  Модель B={B_MAIN}: доля разброса прибыли одного прогона от случайности сценариев {100 * noise / total:.0f}%; "
          f"средние по зёрнам от {Z.mean(1).min():.1f} до {Z.mean(1).max():.1f}")
        J["seed_noise_share"] = float(noise / total)


def sec_edge(d, strat, usd):
    P("\n6. Выгода исполнения к середине на лот: в момент сделки и через 10 с; шаг цены = 10 единиц; блочный интервал")
    J["edge"] = {}
    for name, k in strat:
        f = d.mean(k, "fills")
        if f.sum() == 0:
            P(f"  {name}: исполнений нет")
            continue
        e = {c: boot_ratio(d.mean(k, c), f) for c in ("edge0", "edge10")}
        bp = {c: 100 * float((d.mean(k, c) * usd).sum() / f.sum()) for c in e}
        P(f"  {name}: исполнено {f.mean():.1f} лота на окно")
        P(f"    сразу {ci(e['edge0'], '{:.2f}')} единицы = {bp['edge0']:.3f} базисного пункта; "
          f"через 10 с {ci(e['edge10'], '{:.2f}')} = {bp['edge10']:.3f}")
        J["edge"][name] = dict(fills=float(f.mean()), **e, bp=bp)


def sec_rebate(d, strat, mid, usd):
    P("\n7. Доплата за пассивную сделку, при которой прибыль равна нулю (решения не меняются); отрицательная — запас прибыли")
    P("  Прибыль линейна: pnl0 + доплата·исполнено − c_t·закрыто. В единицах на лот и в базисных пунктах цены; блочный интервал.")
    P(f"  Для сравнения: типичная доплата того времени {-1e4 * TARIFF['пассивная']:.1f} базисного пункта (источник не найден).")
    J["rebate"] = {}
    for name, k in strat:
        f, S, x = d.mean(k, "fills"), d.mean(k, "S_close"), d.mean(k, "pnl")
        if f.sum() == 0:
            continue
        P(f"  {name}")
        J["rebate"][name] = {}
        for label, ct in (("закрытие без комиссии", 0.0), ("закрытие по 0,075%", TARIFF["рыночная"])):
            loss = -(x - ct * mid * S)
            u, bp = boot_ratio(loss, f), boot_ratio(100 * loss * usd, f)
            P(f"    {label}: {ci(u, '{:.2f}')} единицы, {ci(bp, '{:.3f}')} базисного пункта")
            J["rebate"][name][label] = dict(units=u, bp=bp)


def sec_tariff(d, strat, mid, usd, sel):
    P(f"\n8. РАЗВЕДОЧНЫЙ расчёт, тариф: {TARIFF_NOTE}")
    P("  Прибыль на окно в долларах, интервал Стьюдента. Первые строки — те же решения, что при нулевой комиссии.")
    extra = [("модель, тариф учтён в LP", model(tariff="typ"))]
    for r in sel:
        if r["tariff"] == "typ":
            extra.append((f"лесенка, выбранная при этом тарифе ({ladder_name(r)})", (f"ladder{r['delay']}", 0, "prop", "typ")))
    J["tariff"] = {}
    for name, k in strat + [(n, k) for n, k in extra if k in d.rows]:
        f, S = d.mean(k, "fills"), d.mean(k, "S_close")
        s = tstat((d.mean(k, "pnl") - mid * (TARIFF["пассивная"] * f + TARIFF["рыночная"] * S)) * usd)
        share = float(d.mean(k, "asked").sum() / d.mean(k, "decisions").sum())
        P(f"  {name}: {s['mean']:.4f} [{s['lo']:.4f}; {s['hi']:.4f}]; исполнено {f.mean():.1f}, закрыто {S.mean():.1f} лота" +
          (f", решений с заявками {100 * share:.1f}%" if k[0] == "model" else ""))
        J["tariff"][name] = {**s, "fills": float(f.mean()), "close": float(S.mean()), **({"asked": share} if k[0] == "model" else {})}


def main(stage):
    assert abs(t_q(0.975, 55) - 2.0040) < 1e-4 and abs(power(mde(1.0, 50), 1.0, 50, ALPHA) - 0.8) < 1e-6
    d, sel = Data(stage), ladders()
    mid = d.mean(("none", 0, "prop", "zero"), "mid")
    usd = 100.0 / mid                       # единица прибыли в долларах
    if stage == "final":
        P("BTCUSD, 22 октября 2020 — независимая проверка. Лот 100 долларов, Vmax = 25 лотов, окна по 5 минут.")
    else:
        P("ОТЛАДКА НА ОБУЧАЮЩЕМ ДНЕ 21 октября, немногие окна. Проверяется только работа программы, выводов по числам не делать.")
    P(f"Цена {mid.min() / 20:.0f}–{mid.max() / 20:.0f} долларов; единица цены 0,05 доллара; "
      f"базисный пункт = {mid.mean() / 1e4:.1f} единицы, шаг цены = {10 / (mid.mean() / 1e4):.2f} базисного пункта.")
    strat, rival, rival_name, train_mean = strategies(d, sel)
    sec_quality(d)
    sec_profit(d, strat, usd)
    sec_hypotheses(d, rival, rival_name, train_mean, usd, stage)
    sec_edge(d, strat, usd)
    sec_rebate(d, strat, mid, usd)
    sec_tariff(d, strat, mid, usd, sel)
    with open(os.path.join(RES, f"btc_{stage}_stats.txt"), "w") as h:
        h.write("\n".join(_out) + "\n")
    with open(os.path.join(RES, f"btc_{stage}_stats.json"), "w") as h:
        json.dump(J, h, ensure_ascii=False, indent=1, default=float)


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("dev", "final"):
        sys.exit("использование: exp_btc.py dev | final")
    main(sys.argv[1])
