# Главный расчёт по ПЛАН.md: python3 -I code/run.py train|test
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from core import *; import csv,collections as C
part=sys.argv[1]; D=data(last=dt.date(2020,12,31) if part=='train' else None); st=dt.date(2012,10,12) if part=='train' else dt.date(2021,1,1); o=walk(D,st); o=[r for r in o if r['z']['close']>=st]
KEY=[(m,n) for m in('точное','отказ','строка','слой') for n in('прогноз','без')]+[('всегда',1),('всегда',V)]; qr=np.array([(r['z']['close'].year,(r['z']['close'].month-1)//3) for r in o]); ids=[np.where((qr==q).all(1))[0] for q in np.unique(qr,axis=0)]
rng=np.random.default_rng(1); pk=rng.integers(0,len(ids),(10000,len(ids))); P={k:np.array([r[k][2] for r in o]) for k in KEY}
def boot(num,den=None):
    a=np.array([num[i].sum() for i in ids]); b=np.array([(np.ones(len(num)) if den is None else den)[i].sum() for i in ids]); return a[pk].sum(1)/b[pk].sum(1)
def show(nm,e,b,c=0,s=1): p=(1+np.sum(b<=c if s>0 else b>=c))/10001; print(f'{nm}: {e:.2f} [{np.percentile(b,2.5):.2f}; {np.percentile(b,97.5):.2f}], p = {p:.4f}'); return p
g=np.array([r['z']['g'] for r in o])*100; w=np.array([sum(p*fill(1,x) for p,x in scen(r['z']['r'],r['z']['open']>=LOTT)) for r in o]); w13=np.array([sum(p*fill(V,x) for p,x in scen(r['z']['r'],r['z']['open']>=LOTT)) for r in o])
if __name__=='__main__':
    print(part,'размещений',len(o),o[0]['z']['close'],o[-1]['z']['close'],'кварталов',len(ids)); H=[]
    H.append(show('1. простое среднее − взвешенное по доле (один лот), проц. пункта',g.mean()-(w*g).sum()/w.sum(),boot(g)-boot(w*g,w)))
    d=lambda a,b: P[a]-P[b]; E=('точное','прогноз')
    for nm,x in (('2. прогноз против «один лот на всё»',d(E,('всегда',1))),('3. прогноз против без прогноза',d(E,('точное','без'))),('4. прогноз против нуля',P[E]),('5. без прогноза: строка против отказа',d(('строка','без'),('отказ','без'))),('6. с прогнозом: строка против отказа',d(('строка','прогноз'),('отказ','прогноз')))): H.append(show(nm+', рупий',x.mean(),boot(x)))
    a=d(E,('строка','прогноз'))+d(('точное','без'),('строка','без')); b=d(E,('отказ','прогноз'))+d(('точное','без'),('отказ','без')); H.append(show('7. потеря строки − 0,1·потеря отказа, рупий',(a-.1*b).mean(),boot(a-.1*b),0,-1)); print('   доля',round(100*a.sum()/b.sum(),1),'%')
    i=np.argsort(H); m=0; adj=[0]*7
    for r,j in enumerate(i): m=max(m,min(1,(7-r)*H[j])); adj[j]=m
    print('p с поправкой Холма',np.round(adj,4))
    print('простое среднее',g.mean().round(2),'медиана',np.median(g).round(2),'взвешенное: один лот',round((w*g).sum()/w.sum(),2),'13 лотов',round((w13*g).sum()/w13.sum(),2),'средняя доля лота',w.mean().round(3))
    for k in KEY: print(f"{k[0]}/{k[1]}: прибыль {P[k].mean():.0f} [{np.percentile(boot(P[k]),2.5):.0f}; {np.percentile(boot(P[k]),97.5):.0f}], обещание {np.mean([r[k][1] for r in o]):.0f}, лотов {np.mean([r[k][0] for r in o]):.1f}, не подаётся {np.mean([r[k][0]==0 for r in o]):.2f}")
    s=np.array([r['score'] for r in o]); rk=lambda v:np.argsort(np.argsort(v)); print('ранговая корр. прогноза и хода',np.corrcoef(rk(s),rk(g))[0,1].round(3))
    with open(f"{R}/results/{part}.csv",'w',newline='') as f:
        c=csv.writer(f); c.writerow(['close','list','score']+[f'{a}|{b}' for a,b in KEY]+[f'v:{a}|{b}' for a,b in KEY]); [c.writerow([r['z']['close'],r['z']['list'],round(r['score'],5)]+[round(r[k][2],3) for k in KEY]+[r[k][0] for k in KEY]) for r in o]
