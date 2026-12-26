# ПОСЛЕ просмотра результата: чувствительность к модели залога, разрывы базиса, худший месяц. python3 -I code/extra.py
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from model import *
p=load(['train','test']); X,f=features(p); S={h:ridge_walk(p,X,h,day('2020-07-01')) for h in (3,7)}; a=day('2024-01-01'); b=day('2026-12-20')+1; Y=range(2024,2027)
yr=lambda x,a=a,Y=Y:{y:round(float(100*x[max(0,day(f'{y}-01-01')-a):max(0,day(f'{y}-12-31')+1-a)].sum()),2) for y in Y}
mk={'многошаговая':lambda:Multi(p,S[7],6e-4),'простое правило':lambda:threshold(p,f[7],8e-4,0),'порог по прогнозу':lambda:threshold(p,S[3],12e-4,5e-4),'всегда BTC и ETH':lambda:always(p,['BTCUSDT','ETHUSDT'])}
Z={}
for nm,c in mk.items():
    for v,k in (('по плану',{}),('спот засчитан в залог, сгораний нет',dict(liq=1e9))):
        x,o,t,l=simulate(p,c(),a,b,slots=2 if 'BTC' in nm else K,**k); Z[nm,v]=x; q=boot(x)*36500; m={}
        for i,z in enumerate(x): m[date(a+i)[:7]]=m.get(date(a+i)[:7],0)+z*100
        w=min(m,key=m.get); print(f'{nm:18s} {v:36s} {x.mean()*36500:6.2f} [{np.percentile(q,2.5):6.2f}; {np.percentile(q,97.5):6.2f}] % в год сверх кассы; {yr(x)}; худший месяц {w} {m[w]:.2f} %; сгораний {sum(z[2]=="ликвидация" for z in l)}')
d=Z['многошаговая','спот засчитан в залог, сгораний нет']-Z['простое правило','спот засчитан в залог, сгораний нет']; q=boot(d)*36500; print('многошаговая − простое без сгораний:',round(d.mean()*36500,2),np.percentile(q,[2.5,97.5]).round(2))
g=p.pnl-p.F*(1+(p.pc/p.P0-1)/2); I=p.U&np.isfinite(g); z=g[I]; print('суточный ход базиса у монет состава, % стоимости: разброс',round(z.std()*100,3),'; худшие 0,1 %',round(np.quantile(z,.001)*100,2)); o=np.argsort(np.where(I,g,0).ravel())[:8]; print('худшие разрывы:',[(date(k//p.m),p.N[k%p.m],round(float(g.ravel()[k])*100,1)) for k in o])
j=p.N.index('LUNAUSDT'); print('LUNA, май 2022: ставка и базис, % стоимости:',[(date(t),round(float(p.F[t,j])*100,2),round(float(g[t,j])*100,1)) for t in range(day('2022-05-08'),day('2022-05-14'))])
# сколько стоила ставка рынка против кассы на вложенное: 2/3 капитала работает
for y in range(2021,2027):
    t0,t1=day(f'{y}-01-01'),min(b,day(f'{y}-12-31')+1); r=p.rf[t0:t1].mean()*36500; bt=np.nanmean(p.F[t0:t1,p.N.index('BTCUSDT')])*36500; hi=np.nanmean((np.where(p.U,S[7],np.nan)[t0:t1]>8e-4)[p.U[t0:t1]]); print(y,f'BTC: ставка {bt:.1f} % x 2/3 = {bt*2/3:.1f} против кассы {r:.1f}; доля монето-дней с прогнозом выше 8 б.п. {hi:.3f}')
