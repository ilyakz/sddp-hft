# Описательные расчёты из ПЛАН.md: python3 -I code/extra.py train|test
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import core; from core import *; import collections as C
part=sys.argv[1]; D=data(last=dt.date(2020,12,31) if part=='train' else None); st=dt.date(2012,10,12) if part=='train' else dt.date(2021,1,1)
K=[('точное','прогноз'),('точное','без'),('отказ','прогноз'),('отказ','без'),('строка','прогноз'),('строка','без'),('всегда',1)]
W=lambda **k: [r for r in walk(D,st,**k) if r['z']['close']>=st]
def ids(o): q=[(r['z']['close'].year,(r['z']['close'].month-1)//3) for r in o]; return [[i for i,a in enumerate(q) if a==b] for b in sorted(set(q))]
def ci(x,I,seed=1): x=np.asarray(x,float); rng=np.random.default_rng(seed); p=rng.integers(0,len(I),(10000,len(I))); a=np.array([x[i].sum() for i in I]); n=np.array([len(i) for i in I]); b=a[p].sum(1)/n[p].sum(1); return f'{x.mean():.0f} [{np.percentile(b,2.5):.0f}; {np.percentile(b,97.5):.0f}]'
def show(t,o): print(f'{t:36s}',' '.join(f"{a[0][:4]}/{str(a[1])[:4]}:{np.mean([r[a][2] for r in o]):5.0f}" for a in K if a in o[0]))
o=W(); I=ids(o); show('основной',o)
for lb in (1.0001,2.): show(f'лотов на заявителя {lb:.0f}',W(lb=lb))
show('ставка 12 %',W(rate=.12)); show('спрос с шумом 0,5',W(noise=.5)); show('спрос с шумом 1,0',W(noise=1.))
res=[]
for t in range(10): res.append(np.mean([r[('точное','прогноз')][2] for r in W(shuffle=np.random.default_rng(t).permutation(len(D)),modes=('точное',))]))
print('перемешанный прогноз: среднее',round(np.mean(res)),'от',round(min(res)),'до',round(max(res)))
for a in (('точное','прогноз'),('всегда',1)): x=np.array([r[a][2] for r in o]); i=np.argsort(-x); print('без пяти лучших',a,round(np.sort(x)[:-5].mean()),'| лучшие',[(o[j]['z']['name'][:22],round(x[j]),o[j][a][0]) for j in i[:5]],'| худшие',[(o[j]['z']['name'][:22],round(x[j]),o[j][a][0]) for j in i[-5:]])
Y=C.defaultdict(list); [Y[r['z']['close'].year].append(r) for r in o]
for y in sorted(Y): show(f'{y}, размещений {len(Y[y])}',Y[y])
for n in (1,2,5,V):
    m=[r for r in o if r[('точное','прогноз')][0]==n]; print('решений с',n,'лотами',len(m),'прибыль на размещение',round(np.mean([r[('точное','прогноз')][2] for r in m])) if m else '')
print('-- общий предел капитала'); key=('точное','прогноз')
for cap in (13,4,2): a=[x[2] for x in capital(D,o,cap,key,False)]; b=[x[2] for x in capital(D,o,cap,key,True)]; print(cap,'жадно',ci(a,I),'с ценой свободного лота',ci(b,I),'разность',ci(np.array(b)-a,I))
print('-- предел один лот'); core.V=1; o=W(); I=ids(o); show('один лот',o); d=lambda a,b: np.array([r[a][2]-r[b][2] for r in o])
for t,a,b in (('прогноз против «на всё»',('точное','прогноз'),('всегда',1)),('прогноз против без прогноза',('точное','прогноз'),('точное','без')),('строка против отказа, прогноз',('строка','прогноз'),('отказ','прогноз')),('строка против точной',('строка','прогноз'),('точное','прогноз'))): print('  ',t,ci(d(a,b),I))
for k in K: print('  ',k,ci([r[k][2] for r in o],I),'не подаётся',round(np.mean([r[k][0]==0 for r in o]),2),'обещание',round(np.mean([r[k][1] for r in o])))
z=[r for r in o if r[('точное','прогноз')][0]==0]; print('   пропущено',len(z),'средний ход пропущенных',round(100*np.mean([r['z']['g'] for r in z]),1) if z else '','%; взятых',round(100*np.mean([r['z']['g'] for r in o if r[('точное','прогноз')][0]]),1),'%')
