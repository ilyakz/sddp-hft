# Вторая программа, написанная заново: от исходных файлов Tardis до итога главных условий одного дня. python3 -I check_py.py биржа символ день
# Главные условия: H = 60 с, комиссия 0, закрытие по середине, 1080 сценариев, предел — медиана за прошлый час.
import gzip,sys,bisect,statistics as st,datetime as dt,math
from collections import defaultdict
ex,sym,day=sys.argv[1:4]; raw='../data/raw/'; loc=ex=='bitmex'; LAG=-100000 if loc else 2000
t0=int((dt.date.fromisoformat(day)-dt.date(1970,1,1)).days)*86400*10**6
tr=[]                                   # ордера: (время, знак, {цена: объём})
for l in gzip.open(f'{raw}{ex}_{sym}_trades_{day}.csv.gz','rt'):
    a=l.rstrip().split(',')
    if a[0]!=ex or a[5] not in('buy','sell'): continue
    t=int(a[3 if loc else 2])-t0; s=1 if a[5]=='buy' else -1; p=float(a[6]); v=int(float(a[7]))
    if tr and tr[-1][0]==t and tr[-1][1]==s: tr[-1][2][p]=tr[-1][2].get(p,0)+v
    else: tr.append((t,s,{p:v}))
lo=min(min(q[2]) for q in tr)/2; hi=max(max(q[2]) for q in tr)*2
def msgs():
    cur=None; key=None
    for l in gzip.open(f'{raw}{ex}_{sym}_book_{day}.csv.gz','rt'):
        a=l.rstrip().split(',')
        if a[0]!=ex: continue
        p=float(a[6])
        if not lo<=p<=hi: continue
        k=(a[2],a[3],a[4])
        if k!=key:
            if cur: yield cur
            snap=a[4]=='true'; first=snap and not(key is not None and key[2]=='true' and key[1]==a[3])
            cur=(int(a[3 if loc else 2])-t0,first,[]); key=k
        cur[2].append((a[5]=='bid',p,int(float(a[7]))))
    if cur: yield cur
bid={}; ask={}; best=[0.0,0.0]
def top():
    global best
    best=[max(bid) if bid else 0.0,min(ask) if ask else 0.0]
STEP=10**7; LAT=20000; OFF=(0,1,2,4,8)
tick=None; ticks=set()
W=[None]*8641                            # окна: словарь
live=[]
class O: __slots__=('k','c','b','p','ah','eb','pend','tp','x','cr')
state={}                                 # лучшие цены на момент решения
def snapshot(): return (best[0],best[1]) if best[0]>0 and best[1]>best[0] else None
def place(k):
    global live
    now=snapshot()
    if now:
        if k-6 in rec: rec[k-6]['end']=now
        for o in live:
            if k-o.k==6: rec[o.k]['o'][o.c]=(o.p,o.x,o.cr)
    live=[o for o in live if k-o.k<6]
    s=state.get(k)
    if k>8640 or not now or not s: return
    m=(s[0]+s[1])/2; rec[k]={'m':m,'o':{}}
    for b in(True,False):
        last=None
        for l,f in enumerate(OFF):
            d=round(f*1e-4*m/TICK)*TICK
            if l and d==last: continue
            last=d; p=round(s[0]-d if b else s[1]+d,8); side=bid if b else ask
            if not(p<now[1] if b else p>now[0]): continue
            vis=(p>=now[0] or p>=min(side)) if b else (p<=now[1] or p<=max(side))
            if not vis: continue
            o=O(); o.k=k;o.c=(0 if b else 5)+l;o.b=b;o.p=p;o.ah=o.eb=float(side.get(p,0));o.pend=0.0;o.tp=0;o.x=0.0;o.cr=False; live.append(o)
rec={}
def tickof():
    from math import gcd
    g=0
    for l in gzip.open(f'{raw}{ex}_{sym}_book_{day}.csv.gz','rt'):
        a=l.split(',')
        if a[0]==ex: 
            p=float(a[6])
            if lo<=p<=hi: g=gcd(g,round(p*10**5))
    return g/10**5
TICK=tickof()
kd=1; ka=1
def upto(t):
    global kd,ka
    while True:
        Ta=(ka-1)*STEP+LAT if ka<kd and ka<=8641 else math.inf; Td=(kd-1)*STEP if kd<=8641 else math.inf
        if Ta<=Td:
            if Ta>=t: return
            place(ka); ka+=1
        else:
            if Td>=t: return
            state[kd]=snapshot(); kd+=1
def trade(q):
    t,s,L=q
    for o in live:
        if o.b==(s==1): continue
        at=L.get(o.p,0); be=sum(v for p,v in L.items() if (p<o.p if o.b else p>o.p))
        if at+be<=0: continue
        ah=min(o.ah,at) if be>0 else o.ah
        o.x+=max(at+be-ah,0); o.ah=max(ah-at,0); o.pend+=at; o.tp=t
j=0; shown=None; known=False
while j<len(tr) and tr[j][0]<0: j+=1
for t,snap,rows in msgs():
    known|=snap
    if not known: continue
    if shown is None or t>=shown:
        while j<len(tr) and tr[j][0]+LAG<=t:
            upto(tr[j][0])
            if shown is not None: trade(tr[j])
            j+=1
        upto(t)
    if snap: bid.clear(); ask.clear(); best=[0.0,0.0]
    for b,p,v in rows:
        d=bid if b else ask
        if v: d[p]=v
        else: d.pop(p,None)
        if b: best[0]=max(best[0],p) if v else (max(bid,default=0.0) if p==best[0] else best[0])
        else: best[1]=(min(best[1],p) if best[1] else p) if v else (min(ask,default=0.0) if p==best[1] else best[1])
    if shown is not None and t<shown: continue
    shown=t; ok=best[0]>0 and best[1]>best[0]
    for o in live:
        E=float((bid if o.b else ask).get(o.p,0))
        if E<o.eb:
            d=o.eb-E; u=min(d,o.pend); o.pend-=u; d-=u
            if d>0: o.ah*=E/(E+d)
            o.ah=min(o.ah,E)
        if o.pend>0 and t-o.tp>500000: o.pend=0.0
        o.eb=E
        if ok and (best[1]<=o.p if o.b else best[0]>=o.p): o.cr=True
upto(86400*10**6+LAT+1)
L=lambda x:1e4*math.log(x)
T={}                                     # (k, заявка) -> (x по правилу Б, пробой, затраты на единицу)
for k,r in rec.items():
    if 'end' not in r: continue
    e=(L(r['end'][0])+L(r['end'][1]))/2
    for c,(p,x,cr) in r['o'].items(): T[(k,c)]=(x,cr,L(p)-e if c<5 else e-L(p))
def solve(Y,Q):
    n=len(Y); xm=max(Y); vr=max((y for y,q in zip(Y,Q) if q<0),default=0.0); pos=sum(y*q for y,q in zip(Y,Q) if q>0)
    bf=bh=0.0; vf=vh=0.0                   # перебор всех изломов через накопленные суммы
    z=sorted(zip(Y,Q)); s1=s2=0.0; r1=sum(q for _,q in z); r2=sum(q for _,q in z if q<0); i=0
    while i<n:
        b=z[i][0]
        while i<n and z[i][0]==b:
            q=z[i][1]; s1+=q*b; r1-=q
            if q<0: s2+=q*b; r2-=q
            i+=1
        f=s1+b*r1
        if f<bf-1e-12: bf=f; vf=b
        if xm>0:
            h=s2+b*r2+b/xm*pos
            if h<bh-1e-12: bh=h; vh=b
    return vr,vh,vf
for rule in 'АБ':
    tot=defaultdict(float); nw=0; V=0
    for k in range(361,8640-6+1,6):
        last=k-7
        if (k-361)%360<6:
            z=[T[(i,c)][0] for i in range(max(1,last-359),last+1) for c in(0,5) if (i,c) in T and T[(i,c)][0]>0]
            if len(z)>=10: V=st.median(z)
        if V<=0 or not any((k,c) in T for c in range(10)): continue
        nw+=1
        for c in range(10):
            if (k,c) not in T: continue
            Y=[];Q=[]; i=last
            while i>=1 and len(Y)<1080:
                w=T.get((i,c))
                if w: Y.append(1.0 if rule=='А' and w[1] else min(w[0]/V,1.0)); Q.append(w[2])
                i-=1
            if len(Y)<540: continue
            x,cr,q=T[(k,c)]; x=1.0 if rule=='А' and cr else min(x/V,1.0)
            for m,v in zip(('отказ','строка','изломы'),solve(Y,Q)): tot[m]-=q*min(v,x)
    print(rule,'окон',nw,{m:round(v,4) for m,v in tot.items()})
import csv
R=defaultdict(float)
for r in csv.DictReader(open(f'../results/eval/{ex}_{sym}_{day}.csv')):
    if r['kind']=='осн' and r['H']=='60' and r['close']=='середина' and r['fee']=='0.0': R[(r['rule'],r['model'])]+=float(r['profit'])
print('Julia:',{k:round(v,4) for k,v in R.items() if k[1] in('отказ','строка','изломы')})
