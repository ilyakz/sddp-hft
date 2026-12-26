# Вход двумя ногами: купить спот и продать фьючерс за 30 минут. Минутные свечи Binance. python3 -I code/leg.py fetch|run train|test
# Лимитная заявка по последней цене исполнена полностью, если цена прошла её хотя бы на 1 б.п.; частичного исполнения по свечам не видно, поэтому x равен 0 или X.
import sys,os,io,zipfile,subprocess,csv,datetime as dt,numpy as np
from concurrent.futures import ThreadPoolExecutor
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); C=('BTCUSDT','ETHUSDT','SOLUSDT','DOGEUSDT'); H=30; DAYS=10
ST={'train':[f'{y}-{m}-01' for y in (2021,2022,2023) for m in ('03','09')],'test':[f'{y}-{m}-01' for y in (2024,2025,2026) for m in ('02','05','08','11')]}
MK=dict(spot=.0010,perp=.0002); TK=dict(spot=.0010,perp=.0005); HS=.0001
def path(k,s,d): return f'{R}/data/min/{k}_{s}_{d}.npy'
def fetch(j):
    k,s,d=j; f=path(k,s,d)
    if os.path.exists(f): return 1
    u=f"https://data.binance.vision/data/{'spot' if k=='spot' else 'futures/um'}/daily/klines/{s}/1m/{s}-1m-{d}.zip"; b=subprocess.run(['curl','-sSf','-m','40',u],capture_output=True).stdout
    if not b: return 0
    L=zipfile.ZipFile(io.BytesIO(b)); A=np.full((1440,3),np.nan)
    for r in csv.reader(io.TextIOWrapper(L.open(L.namelist()[0]))):
        if r[0].isdigit(): t=int(r[0]); t//=1000 if t>1e14 else 1; A[(t//60000)%1440]=[float(r[2]),float(r[3]),float(r[4])]
    np.save(f,A.astype(np.float64)); return 1
def jobs(part): return [(k,s,(dt.date.fromisoformat(a)+dt.timedelta(i)).isoformat()) for a in ST[part] for i in range(DAYS) for s in C for k in ('spot','perp')]
def windows(k,s,a):     # для каждого окна: исполнена ли заявка, цена в конце, всё относительно цены в начале; знак: цена хуже для нас > 0
    D=[path(k,s,(dt.date.fromisoformat(a)+dt.timedelta(i)).isoformat()) for i in range(DAYS)]
    if not all(map(os.path.exists,D)): return None
    A=np.concatenate([np.load(x) for x in D])
    for i in np.where(np.isnan(A[:,2]))[0]: A[i]=A[i-1,2] if i else np.nan      # минута без сделок: цена прежняя
    t=np.arange(H,len(A)-H+1,H); S=A[t-1,2]; sg=1 if k=='spot' else -1
    lo=np.array([np.nanmin(A[i:i+H,1]) for i in t]); hi=np.array([np.nanmax(A[i:i+H,0]) for i in t]); E=A[t+H-1,2]; fill=(lo<=S*(1-1e-4)) if sg==1 else (hi>=S*(1+1e-4)); return fill,sg*(E/S-1)
def run(part,W=240):
    out=[]
    for a in ST[part]:
        for s in C:
            L={k:windows(k,s,a) for k in ('spot','perp')}
            if any(v is None for v in L.values()): print('нет данных',a,s); continue
            n=len(L['spot'][0]); tot={m:np.zeros(n) for m in ('рынок','лимит всегда','точное','отказ','строка','обещание отказа')}; use={m:0 for m in tot}
            for k,(fill,e) in L.items():
                now=TK[k]+HS; end=e+TK[k]+HS; lim=np.full(n,MK[k]); q=lim-end      # выигрыш (<0) или потеря (>0) от исполнения против ожидания конца окна
                for i in range(W,n):
                    f,ee,qq=fill[i-W:i],end[i-W:i],q[i-W:i]; base=ee.mean(); g=base+(f*np.minimum(qq,0)).mean(); ex=base+(f*qq).mean(); row=ex      # x равен 0 или X, поэтому строка F>=v*x/X точна
                    act=lim[i] if fill[i] else end[i]
                    for m,c in (('рынок',False),('лимит всегда',True),('точное',ex<now),('отказ',g<now),('строка',row<now)): tot[m][i]+=act if c else now; use[m]+=c
                    tot['обещание отказа'][i]+=min(g,now)
            out.append((a,s,{m:v[W:]*1e4 for m,v in tot.items()},{m:use[m]/2/(n-W) for m in use},L))
    return out
if __name__=='__main__':
    os.makedirs(f'{R}/data/min',exist_ok=True); what,part=sys.argv[1:3]
    if what=='fetch':
        J=jobs(part)
        with ThreadPoolExecutor(3) as ex: r=list(ex.map(fetch,J)); print('файлов',sum(r),'из',len(J),'; нет:',[j for j,x in zip(J,r) if not x][:8])
    else:
        o=run(part); M=list(o[0][2]); Z={m:np.concatenate([x[2][m] for x in o]) for m in M}; print(part,'решений',len(Z['рынок']),'; затраты входа обеими ногами, б.п. (среднее; разброс); доля лимитных')
        for m in M: print(f"  {m:16s} {Z[m].mean():6.2f}  {Z[m].std():6.1f}  {np.mean([x[3][m] for x in o]):.2f}")
        rng=np.random.default_rng(1); B=sorted({x[0] for x in o})      # блок — десять суток одного квартала, все монеты вместе
        for nm,u,v in (('отказ − строка','отказ','строка'),('строка − рынок','строка','рынок'),('отказ − рынок','отказ','рынок')):
            d=np.array([np.mean([ (x[2][u]-x[2][v]).mean() for x in o if x[0]==b]) for b in B]); q=d[rng.integers(0,len(d),(10000,len(d)))].mean(1); print(f'  {nm}: {d.mean():.2f} [{np.percentile(q,2.5):.2f}; {np.percentile(q,97.5):.2f}] б.п.; по блокам',d.round(2))
        for k in ('spot','perp'):
            f=np.concatenate([x[4][k][0] for x in o]); e=np.concatenate([x[4][k][1] for x in o])*1e4; print(f'  {k}: исполнена {f.mean():.2f}; ход к концу окна против нас, если исполнена {e[f].mean():.1f}, если нет {e[~f].mean():.1f} б.п.')
        one=np.concatenate([x[4]['spot'][0]!=x[4]['perp'][0] for x in o]); print('  исполнена ровно одна нога:',one.mean().round(3))
