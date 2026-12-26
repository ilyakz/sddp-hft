# Описательно: ставка вечных фьючерсов Binance на акции, индексы и товары, запущенных до мая 2026. Самих акций на этой бирже нет, поэтому прибыль не считается.
import json,os,datetime as dt,numpy as np,sys; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from fetch import get,R,time
E=[(s['symbol'],s['underlyingType'],s['onboardDate']) for s in json.load(open(f'{R}/data/exinfo.json'))['symbols'] if s['contractType']=='TRADIFI_PERPETUAL' and s['onboardDate']<dt.datetime(2026,5,1,tzinfo=dt.UTC).timestamp()*1000]; f=f'{R}/data/stocks.json'; END=dt.datetime(2026,12,21,tzinfo=dt.UTC).timestamp()*1000
D=json.load(open(f)) if os.path.exists(f) else {}
for s,u,t in E:
    if s in D: continue
    o=[]; a=t
    while True:
        d=get(f'https://fapi.binance.com/fapi/v1/fundingRate?symbol={s}&startTime={a}&endTime={int(END)-1}&limit=1000'); time.sleep(1.2)
        o+=[(x['fundingTime'],float(x['fundingRate'])) for x in d or []]
        if not d or len(d)<1000: break
        a=d[-1]['fundingTime']+1
    D[s]=o
json.dump(D,open(f,'w')); G={}
for s,u,t in E:
    q={}
    for x,r in D[s]: k=int((x-60000)//86400000); q[k]=q.get(k,0)+r
    v=np.array([q[k] for k in sorted(q)][1:]); G.setdefault('акции и индексы' if 'EQUITY' in u else 'товары',{})[s]=v
for g,S in G.items():
    m={s:v.mean()*36500 for s,v in S.items()}; A=[];B=[]
    for v in S.values():
        c=np.r_[0,np.cumsum(v)]
        for t in range(7,len(v)-6): A.append((c[t]-c[t-7])/7); B.append((c[t+7]-c[t])/7)
    A,B=np.array(A),np.array(B); al=np.concatenate(list(S.values())); print(f'{g}: инструментов {len(S)}, суток {len(al)}; средняя ставка {al.mean()*36500:.1f} % в год, медиана по инструментам {np.median(list(m.values())):.1f}; дней дороже 8 б.п. {np.mean(al>8e-4):.3f}; ставка отрицательна {np.mean(al<0):.2f}; среднее за 7 суток против следующих 7: корреляция {np.corrcoef(A,B)[0,1]:.2f}, убирает {100*(1-np.mean((B-A)**2)/np.var(B)):.0f} % разброса'); print('   ',' '.join(f'{s[:-4]}:{x:.0f}' for s,x in sorted(m.items(),key=lambda z:-z[1])))
