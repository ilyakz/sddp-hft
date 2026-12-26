# Проверка по ПЛАН.md: python3 -I code/eval.py train|test
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from model import *
part=sys.argv[1]; p=load(['train'] if part=='train' else ['train','test']); X,f=features(p); a=day('2021-01-01') if part=='train' else day('2024-01-01'); b=p.n if part=='train' else day('2026-12-20')+1; Y=range(2021,2024) if part=='train' else range(2024,2027)
S={h:ridge_walk(p,X,h,day('2020-07-01')) for h in (1,3,7,14)}; PV={}
yr=lambda x:{y:round(float(100*x[max(0,day(f'{y}-01-01')-a):max(0,day(f'{y}-12-31')+1-a)].sum()),2) for y in Y}
print(part,date(a),date(b-1),'суток',b-a); print('ставка состава по годам, б.п. в сутки (доход до издержек, % в год на вложенное):',{y:(round(float(np.nanmean(np.where(p.U,p.F,np.nan)[day(f'{y}-01-01'):min(b,day(f'{y}-12-31')+1)]))*1e4,2),round(float(np.nanmean(p.F[day(f'{y}-01-01'):min(b,day(f'{y}-12-31')+1),p.N.index('BTCUSDT')]))*36500,1)) for y in Y},'(вторая цифра — BTC)'); print('касса, % в год:',{y:round(float(p.rf[day(f'{y}-01-01'):min(b,day(f'{y}-12-31')+1)].mean()*36500),2) for y in Y})
I0=p.U&np.isfinite(X).all(2); I0[:a]=False; I0[b:]=False; best={1:1,3:3,7:3,14:30}       # лучший наивный выбран на 2021–2023
for h in (1,3,7,14):
    T=target(p,h); I=I0&np.isfinite(T)&np.isfinite(S[h]); e0=np.where(I,(T-f[best[h]])**2,np.nan); e1=np.where(I,(T-S[h])**2,np.nan); d=np.nansum(e0-e1,1)[a:b]; n=np.nansum(e0,1)[a:b]; r=np.random.default_rng(1); ix=[np.arange(i,min(i+14,b-a)) for i in range(0,b-a,14)]; q=r.integers(0,len(ix),(10000,len(ix))); Dd=np.array([d[i].sum() for i in ix]); Nn=np.array([n[i].sum() for i in ix]); z=100*Dd[q].sum(1)/Nn[q].sum(1)
    oth={w:round(float(100*(1-np.nansum(e1)/np.nansum(np.where(I,(T-f[w])**2,np.nan)))),1) for w in f}; print(f'прогноз на {h:2d} сут.: убирает {100*d.sum()/n.sum():.1f} % [{np.percentile(z,2.5):.1f}; {np.percentile(z,97.5):.1f}] квадрата ошибки наивного «среднее {best[h]}»; против других средних {oth}; модуля {100*(1-np.nanmean(np.where(I,np.abs(T-S[h]),np.nan))/np.nanmean(np.where(I,np.abs(T-f[best[h]]),np.nan))):.1f} %; корреляция {np.corrcoef(T[I],S[h][I])[0,1]:.2f}')
    if h==7: PV['П1 прогноз лучше наивного']=(1+np.sum(z<=0))/10001
top5=lambda t,h:list(np.argsort(-np.where(p.U[t]&np.isfinite(p.P0[t]),np.nan_to_num(np.fmin(p.pq,p.sq)[t-30:t].sum(0)),-1))[:K]) if date(t)[8:]=='01' or not h else list(h)
mk={'многошаговая':lambda s=SIDE:Multi(p,S[7],6e-4,side=s),'простое правило':lambda s=SIDE:threshold(p,f[7],8e-4,0),'порог по прогнозу':lambda s=SIDE:threshold(p,S[3],12e-4,5e-4),'многошаговая без прогноза':lambda s=SIDE:Multi(p,f[7],6e-4,side=s),'всегда BTC и ETH':lambda s=SIDE:always(p,['BTCUSDT','ETHUSDT']),'всегда пять крупнейших':lambda s=SIDE:top5}
Z={}; 
for nm,c in mk.items():
    x,o,t,l,pt,hd=simulate(p,c(),a,b,slots=2 if 'BTC' in nm else K,detail=True); Z[nm]=x; print(line(nm,x,o,t)); print('    по годам, % сверх кассы:',yr(x),'; ставка, базис, издержки за всё время, %:',(100*pt.sum(0)).round(1),'; средний срок позиции',round(float(np.mean(hd)),1) if hd else '—','сут.; событий',len(l),l[:6])
    np.savetxt(f'{R}/results/daily_{part}_{list(mk).index(nm)}.csv',np.column_stack([np.arange(a,b),x,o]),delimiter=',',fmt=['%d','%.10f','%.3f'])
def pv(n,x,B=14): q=boot(x,B); PV[n]=(1+np.sum(q<=0))/10001
d=Z['многошаговая']-Z['простое правило']; pv('П2 многошаговая лучше простого правила',d); pv('П3 многошаговая лучше кассы',Z['многошаговая']); pv('П4 всегда BTC и ETH лучше кассы',Z['всегда BTC и ETH'])
for n,u,v in (('многошаговая − простое правило','многошаговая','простое правило'),('порог по прогнозу − простое правило','порог по прогнозу','простое правило'),('многошаговая − многошаговая без прогноза','многошаговая','многошаговая без прогноза'),('многошаговая − всегда BTC и ETH','многошаговая','всегда BTC и ETH')):
    x=Z[u]-Z[v]; print(n+':',round(x.mean()*36500,2),*(f'[{np.percentile(q,2.5):.2f}; {np.percentile(q,97.5):.2f}] (блоки {B})' for B in (14,28) for q in [boot(x,B)*36500]),'% в год; по годам',yr(x))
print('издержки одной стороны, б.п. -> % в год сверх кассы: многошаговая | простое правило | всегда BTC и ETH')
for k in (0,.25,.5,1,1.5,2): print('  ',round(SIDE*k*1e4,1),*(round(float(simulate(p,mk[n](max(SIDE*k,1e-6)),a,b,side=SIDE*k,slots=2 if 'BTC' in n else K)[0].mean()*36500),2) for n in ('многошаговая','простое правило','всегда BTC и ETH')))
lagS={h:np.vstack([np.full(p.m,np.nan),S[h][:-1]]) for h in (7,)}; print('решение с опозданием на сутки, многошаговая:',round(float(simulate(p,Multi(p,lagS[7],6e-4),a,b)[0].mean()*36500),2))
r=np.random.default_rng(3); sh=S[7].copy()
for t in range(a,b): j=np.where(p.U[t]&np.isfinite(sh[t]))[0]; sh[t,j]=sh[t,r.permutation(j)]
print('прогноз, перемешанный между монетами, многошаговая:',round(float(simulate(p,Multi(p,sh,6e-4),a,b)[0].mean()*36500),2))
gone=[(p.N[j],date(np.where(np.isfinite(p.pc[:,j]))[0][-1])) for j in range(p.m) if p.U[a:b,j].any() and np.isnan(p.pc[b-1,j])]; print('монеты состава, снятые с торгов до конца:',gone)
import json; json.dump(PV,open(f'{R}/results/pv_{part}.json','w'),ensure_ascii=False); print('p без поправки:',{k:round(v,4) for k,v in PV.items()})
