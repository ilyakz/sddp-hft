# Заявка розничного инвестора на первичное размещение, Индия. Объём v — лоты от 0 до 13 (розничный предел 200 тыс. рупий, лот около 15 тыс.).
# Исполнение min(v, x): при недоборе дают всё, при переподписке — один лот по жребию. До октября 2012 года — пропорционально спросу.
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from load import *; import numpy as np
V=13; LOT=15000.; SELL=.0015; LB=1.25      # LB — сколько лотов в среднем просит один заявитель: спрос в лотах больше числа заявителей
LOTT=dt.date(2012,10,12); T12=dt.date(2010,5,1); T3=dt.date(2023,12,1); RATE=.06
def bday(d,n):       # n рабочих дней вперёд или назад
    e=1 if n>0 else -1
    while n: d+=dt.timedelta(e); n-=e*(d.weekday()<5)
    return d
def data(first=None,last=None):
    X=[]
    for r in india()[1]:
        d=date(r['A']); v=[num(r.get(c)) for c in 'CDEFGHI']
        if None in v or (last and d>last) or (first and d<first): continue
        if v[3]==0 or v[6]<=0: continue      # нет розничной категории (трасты) или нет цены открытия
        lag=12 if d<T12 else 3 if d>=T3 else 6; lst=d; close=bday(d,-lag); op=bday(close,-2)      # дата в таблице — начало торгов
        X.append(dict(name=r['B'],open=op,close=close,list=lst,days=(lst-close).days,size=v[0],q=v[1],h=v[2],r=v[3],tot=v[4],offer=v[5],g=v[6]/v[5]-1))
    return sorted(X,key=lambda z:(z['close'],z['name']))
def share(r,lott,lb=None):
    """(доля лота по жребию p, полностью ли, доля остатка s): ожидаемый объём при заявке v: r<=1: v; жребий: p; лотов хватает каждому: 1+s(v-1); пропорционально: v/r"""
    lb=lb or LB
    if r<=1: return 'всё',1.
    if not lott: return 'доля',1/r
    A=r/lb
    if A>=1: return 'жребий',1/A
    return 'лот+',(1/A-1)/(lb-1)
def scen(r,lott,lb=None):          # исходы (вероятность, x в лотах или множитель): исполнение min(v,x)
    k,a=share(r,lott,lb)
    if k=='всё': return [(1.,('min',V))]
    if k=='жребий': return [(a,('min',1)),(1-a,('min',0))]
    if k=='доля': return [(1.,('mul',a))]
    return [(1.,('plus',a))]
def fill(v,o):
    k,a=o
    return min(v,a) if k=='min' else v*a if k=='mul' else (0. if v==0 else 1+a*(v-1))
def full(o): return fill(V,o)
def money(z,v,lb=None,rate=None):      # ожидаемая прибыль в рупиях, исполнение принудительное
    lott=z['open']>=LOTT; return LOT*(sum(p*fill(v,o) for p,o in scen(z['r'],lott,lb))*(z['g']-SELL)-v*(RATE if rate is None else rate)*z['days']/365)
def value(mode,S,v,days,lott,lb=None,rate=None):     # S — сценарии (вес, g, r)
    s=0.
    for w,g,r in S:
        for p,o in scen(r,lott,lb):
            f=fill(v,o); m=g-SELL; must=f if mode=='точное' else 0. if mode=='отказ' else v*full(o)/V
            if mode=='слой': f=must
            s+=w*p*(m*f if m>0 else m*must)
    return LOT*(s-v*(RATE if rate is None else rate)*days/365)
def decide(mode,S,days,lott,**k):
    u=[value(mode,S,v,days,lott,**k) for v in range(V+1)]; v=max(range(V+1),key=lambda i:(round(u[i],6),-i)); return v,u
def feats(z,past,use=('q','h','size','hot')):
    rec=[p['g'] for p in past[-10:]]; f=dict(q=np.log1p(z['q']),h=np.log1p(z['h']),size=np.log(z['size']),hot=np.mean(rec) if rec else 0.); return [f[u] for u in use]
def ridge(X,y,lam):
    m,s=X.mean(0),X.std(0)+1e-9; Z=(X-m)/s; b=np.linalg.solve(Z.T@Z+lam*np.eye(Z.shape[1]),Z.T@(y-y.mean())); return lambda x:(np.asarray(x)-m)/s@b+y.mean()
def walk(D,start,k=20,lam=3.,M=30,shuffle=None,noise=0.,lb=None,rate=None,use=('q','h','size','hot'),modes=('точное','отказ','строка','слой')):
    """Для каждого размещения: решение по тому, что известно в день закрытия книги. Прошлые размещения — только уже вышедшие на биржу."""
    rng=np.random.default_rng(5); out=[]; F={}
    for i,z in enumerate(D):
        past=[p for p in D[:i] if p['list']<z['close']]; zz=dict(z)
        if noise: zz['q']*=np.exp(rng.normal(-noise/2,noise)); zz['h']*=np.exp(rng.normal(-noise/2,noise))
        F[id(z)]=feats(zz,past,use)
        if z['close']<start or len(past)<40: continue
        lott=z['open']>=LOTT; X=np.array([F[id(p)] for p in past]); y=np.log1p([p['g'] for p in past]); x=F[id(z)]
        if shuffle is not None: x=F[id(D[shuffle[i]])] if id(D[shuffle[i]]) in F else x
        f=ridge(X,y,lam); sc=f(x); near=np.argsort(np.abs(np.array([f(a) for a in X])-sc))[:k]; kw=dict(lb=lb,rate=rate)
        S1=[(1/k,past[j]['g'],past[j]['r']) for j in near]; S0=[(1/len(past[-M:]),p['g'],p['r']) for p in past[-M:]]; row=dict(z=z,score=sc,u={})
        for m in modes:
            for nm,S in (('прогноз',S1),('без',S0)): v,u=decide(m,S,z['days'],lott,**kw); row[(m,nm)]=(v,u[v],money(z,v,**kw)); row['u'][(m,nm)]=u
        for v in (1,V): row[('всегда',v)]=(v,0.,money(z,v,**kw))
        out.append(row)
    return out
def capital(D,o,cap,key,plan,lams=(0,1,2,5,10,20,40),back=730,lb=None,rate=None,k=20,lam=3.,M=30):
    """Общий предел капитала cap лотов. plan=False: брать лучшее из свободного (жадно). plan=True: свободный лот-день стоит λ рупий; λ выбирается по прошлым решениям за back дней."""
    U=[r['u'][key] for r in o]; Z=[r['z'] for r in o]; hist=[]; busy=[]; res=[]
    def pick(u,z,l,free): return max(range(min(V,free)+1),key=lambda v:(round(u[v]-l*v*z['days'],6),-v))
    def sim(I,l):
        b=[]; s=0.
        for i in I:
            z=Z[i]; b=[(e,v) for e,v in b if e>z['close']]; v=pick(U[i],z,l,cap-sum(x for _,x in b)); s+=money(z,v,lb,rate); b.append((z['list'],v))
        return s
    for i,z in enumerate(Z):
        l=0
        if plan:
            I=[j for j in range(i) if Z[j]['list']<z['close'] and (z['close']-Z[j]['close']).days<=back]
            if len(I)>=15: l=max(lams,key=lambda q:(sim(I,q),-q))
        busy=[(e,v) for e,v in busy if e>z['close']]; v=pick(U[i],z,l,cap-sum(x for _,x in busy)); busy.append((z['list'],v)); res.append((v,l,money(z,v,lb,rate)))
    return res
