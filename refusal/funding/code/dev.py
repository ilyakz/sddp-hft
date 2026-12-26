# Настройка на 2020–2023 годах. python3 -I code/dev.py
import sys,os,itertools; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from model import *
p=load(['train']); X,f=features(p); a=day('2021-01-01'); b=p.n; I0=p.U&np.isfinite(X).all(2)
print('дней',b-a,'средняя ставка состава по годам, б.п. в сутки:',{y:round(float(np.nanmean(np.where(p.U,p.F,np.nan)[day(f'{y}-01-01'):day(f'{y}-12-31')]))*1e4,2) for y in range(2020,2024)})
naive={'ноль':np.zeros_like(p.F),'по умолчанию 3 б.п.':np.full_like(p.F,3e-4)}|{f'среднее {w}':f[w] for w in f}; S={}
for h in (1,3,7,14):
    T=target(p,h); g=ridge_walk(p,X,h,day('2020-07-01')); S[h]=g; I=I0.copy(); I[:a]=False; I&=np.isfinite(T)&np.isfinite(g); e={k:float(np.mean((T[I]-v[I])**2)) for k,v in naive.items()}; ae={k:float(np.mean(np.abs(T[I]-v[I]))) for k,v in naive.items()}; k=min(e,key=e.get); ka=min(ae,key=ae.get)
    print(f'горизонт {h:2d}: лучший наивный «{k}»; прогноз убирает {100*(1-np.mean((T[I]-g[I])**2)/e[k]):.1f} % квадрата ошибки, {100*(1-np.mean(np.abs(T[I]-g[I]))/ae[ka]):.1f} % модуля (против «{ka}»); против среднего обучающего {100*(1-np.mean((T[I]-g[I])**2)/np.var(T[I])):.0f} %')
R0={}
def run(n,ch,**k): x,o,t,l=simulate(p,ch,a,b,**k); R0[n]=(x,o,t,l); return x.sum()
run('всегда BTC и ETH',always(p,['BTCUSDT','ETHUSDT']),slots=2); run('всегда пять крупнейших',lambda t,h:list(np.argsort(-np.where(p.U[t]&np.isfinite(p.P0[t]),np.nan_to_num(np.fmin(p.pq,p.sq)[t-30:t].sum(0)),-1))[:K]) if date(t)[8:]=='01' or not h else [j for j in h])
best=[]
for src,sg in [(f'среднее {w}',f[w]) for w in (1,3,7,14,30)]+[(f'прогноз {h}',S[h]) for h in (1,3,7,14)]:
    for en,le in itertools.product((3,5,8,12,16,24),(0,1,2,3,5,8)):
        if le<en: best.append((run((src,en,le),threshold(p,sg,en*1e-4,le*1e-4)),src,en,le))
simple=max(x for x in best if x[1].startswith('среднее')); fc=max(x for x in best if x[1].startswith('прогноз')); print('лучшее простое правило',simple,'\nлучший порог по прогнозу',fc)
mb=[]
for src,sg in (('среднее 7',f[7]),('среднее 3',f[3]),('прогноз 1',S[1]),('прогноз 3',S[3]),('прогноз 7',S[7]),('прогноз 14',S[14])):
    for lam in (0,1,2,4,6): mb.append((run(('многошаговая',src,lam),Multi(p,sg,lam*1e-4)),src,lam))
print('многошаговая, лучшие:',sorted(mb,reverse=True)[:6]); m=max(x for x in mb)
for n,k in (('всегда BTC и ETH',)*2,('всегда пять крупнейших',)*2,('простое правило',simple[1:]),('порог по прогнозу',fc[1:]),('многошаговая',('многошаговая',)+m[1:])):
    x,o,t,l=R0[k]; print(line(n,x,o,t),l[:4],len(l)); print('     по годам, % сверх кассы:',{y:round(100*x[day(f'{y}-01-01')-a:day(f'{y}-12-31')+1-a].sum(),2) for y in (2021,2022,2023)})
d=R0[('многошаговая',)+m[1:]][0]-R0[simple[1:]][0]; q=boot(d)*36500; print('многошаговая − простое',round(d.mean()*36500,2),np.percentile(q,[2.5,97.5]).round(2))
