"""Данные и показатели для портфельной проверки. Только стандартная библиотека и numpy.
Data loading and statistics for the portfolio study. Standard library and numpy only."""
import csv, datetime as dt, json, zipfile
from pathlib import Path
import numpy as np

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT.parent / "data"
END = dt.date(2026, 12, 23)

# ---------- данные ----------

def yahoo(t):
    """Даты и цены с дивидендами."""
    r = json.load(open(DATA / "yahoo" / f"{t}.json"))["chart"]["result"][0]
    off = r["meta"].get("gmtoffset", 0)
    out = {dt.datetime.fromtimestamp(a + off, dt.timezone.utc).date(): b
           for a, b in zip(r["timestamp"], r["indicators"]["adjclose"][0]["adjclose"]) if b}
    d = sorted(x for x in out if x <= END)
    return d, np.array([out[x] for x in d])

def french(kind="daily"):
    """Доходности 10 отраслей в долях: даты, названия, таблица."""
    f = {"daily": "10_Industry_Portfolios_daily_CSV.zip", "monthly": "10_Industry_Portfolios_CSV.zip"}[kind]
    z = zipfile.ZipFile(DATA / "french" / f)
    lines = z.read(z.namelist()[0]).decode("latin1").splitlines()
    i = next(k for k, l in enumerate(lines) if l.startswith(",NoDur"))
    names, d, rows = [x.strip() for x in lines[i].split(",")[1:]], [], []
    for l in lines[i + 1:]:
        p = [x.strip() for x in l.split(",")]
        if not p[0].isdigit():
            break
        d.append(dt.date(int(p[0][:4]), int(p[0][4:6]), int(p[0][6:]) if kind == "daily" else 1))
        rows.append([float(x) for x in p[1:]])
    R = np.array(rows)
    assert (R > -99).all(), "есть пропуски"
    return d, names, R / 100

_tb = None
def cash(dates):
    """Доходность денег за промежуток, заканчивающийся в дате k; ставка известна в начале промежутка."""
    global _tb
    if _tb is None:
        rows = list(csv.reader(open(DATA / "fred" / "DTB3.csv")))[1:]
        rows = [(dt.date.fromisoformat(a).toordinal(), float(b)) for a, b in rows if b not in ("", ".")]
        _tb = np.array([r[0] for r in rows]), np.array([r[1] for r in rows])
    o = np.array([x.toordinal() for x in dates])
    k = np.searchsorted(_tb[0], o, side="right") - 1
    y = np.where(k >= 0, _tb[1][np.maximum(k, 0)], 0.0) / 100
    out = np.zeros(len(o))
    out[1:] = (1 - y[:-1] * 91 / 360) ** (-np.diff(o) / 91) - 1
    return out

# ---------- показатели ----------

def drawdown(r):
    x = np.cumprod(np.r_[1.0, 1 + r])
    return float((1 - x / np.maximum.accumulate(x)).max())

def by_month(dates, r):
    """Месячные доходности из дневных: ключи (год, месяц) и таблица."""
    key = np.array([d.year * 12 + d.month - 1 for d in dates])
    k, start = np.unique(key, return_index=True)
    lr = np.log1p(r)
    return k, np.expm1(np.add.reduceat(lr, start, axis=0))

def sharpe(x, per=12):
    s = x.std(-1, ddof=1)
    return np.where(s > 0, per ** .5 * x.mean(-1) / np.where(s > 0, s, 1), 0.0)

def blocks(n, b, draws=5000, seed=20261225):
    g = np.random.default_rng(seed)
    s = g.integers(0, n, (draws, -(-n // b), 1))
    return ((s + np.arange(b)) % n).reshape(draws, -1)[:, :n]

def compare(f, idx):
    """f(индексы) — разность; возвращает значение, 95% интервал и двустороннее p со сдвигом к нулю."""
    pt = float(f(np.arange(idx.shape[1])))
    d = f(idx)
    lo, hi = np.quantile(d, [.025, .975])
    return pt, lo, hi, (1 + (np.abs(d - pt) >= abs(pt)).sum()) / (1 + len(d)), d.std(ddof=1)

def holm(ps):
    out, top = np.empty(len(ps)), 0.0
    for r, i in enumerate(np.argsort(ps)):
        top = max(top, min(1.0, (len(ps) - r) * ps[i]))
        out[i] = top
    return out

head = lambda c: print("| " + " | ".join(c) + " |\n|" + "---|" * len(c))
row = lambda c: print("| " + " | ".join(str(x) for x in c) + " |")
