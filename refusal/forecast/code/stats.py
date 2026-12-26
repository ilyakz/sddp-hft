# Проверки по ПЛАН.md: python3 -I code/stats.py train|test
import csv,sys,os,numpy as np,collections as C
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); part=sys.argv[1]; S=C.defaultdict(list); V=C.defaultdict(list); dts=None
for a in ('DK1','DK2'):
    for N in (81,321):
        for r in csv.DictReader(open(f'{R}/results/daily_{part}_{a}_{N}.csv')): k=(a,N,r['pay'],r['method']); S[k].append(float(r['profit'])); V[k].append(float(r['v'])); (dts:=dts or []) ; (k==('DK1',81,'рынок','полная')) and dts.append(r['date'])
S={k:np.array(v) for k,v in S.items()}; T=len(dts); A=('DK1','DK2'); NN=(81,321); B=10000
def boot(n,d,W):
    ix=[np.arange(i,min(i+W,T)) for i in range(0,T,W)]; p=np.random.default_rng(1).integers(0,len(ix),(B,len(ix))); x=np.array([n[i].sum() for i in ix]); y=np.array([d[i].sum() for i in ix]); return 100*x[p].sum(1)/y[p].sum(1)
def cmp(pay,m1,m2,cells=None,W=14):
    c=cells or [(a,N) for a in A for N in NN]; n=sum(S[(a,N,pay,m1)]-S[(a,N,pay,m2)] for a,N in c); d=sum(S[(a,N,pay,m2)] for a,N in c); b=boot(n,d,W); return 100*n.sum()/d.sum(),b,n.sum()
f=lambda e,b: f'{e:6.2f} [{np.percentile(b,2.5):.2f}; {np.percentile(b,97.5):.2f}]'
sm=[(a,81) for a in A]; H=[('П1 прогноз против среднего за 28 сут, рынок','рынок','полная','полная, среднее28',None,0,1),('П2 полная модель против простого правила с тем же прогнозом, рынок','рынок','полная','правило',None,0,1),
 ('П3 полная модель против плана по одному сценарию, рынок','рынок','полная','один сценарий',None,0,1),('П4 одна строка против права отказа, твёрдая цена, запас 10 ч','твёрдая','строка','отказ',sm,0,1),('П5 одна строка теряет меньше 0,5 % против точной, твёрдая цена, запас 10 ч','твёрдая','строка','полная',sm,-.5,1)]
print(f'{part}: суток {T}, блоков по 14: {-(-T//14)}'); P=[]
for nm,pay,m1,m2,c,z,_ in H:
    e,b,s=cmp(pay,m1,m2,c); p=(1+np.sum(b<=z))/(B+1); P.append(p); e2,b2,_=cmp(pay,m1,m2,c,28); print(f'{nm}: {f(e,b)} %, {s/1e6:.2f} млн евро, p = {p:.4f}; блоки по 28: {f(e2,b2)}')
o=np.argsort(P); adj=np.zeros(5); m=0
for r,i in enumerate(o): m=max(m,min(1,(5-r)*P[i])); adj[i]=m
print('p с поправкой Холма:',np.round(adj,4))
pays=('рынок','твёрдая','без резерва','рынок+500','твёрдая+500')
for pay in pays:
    print('--',pay,'| прибыль, млн евро, и средний резерв'); ms=[k[3] for k in S if k[:3]==('DK1',81,pay)]
    for m in ms: print(f'   {m:22s}',' | '.join(f"{a} {'10' if N==81 else '40'} ч: {S[(a,N,pay,m)].sum()/1e6:6.2f} ({np.mean(V[(a,N,pay,m)]):4.1f})" for N in NN for a in A))
print('-- описательно, % (блоки по 14)')
D=[('рынок','полная','полная, среднее28'),('рынок','полная','полная, без погоды'),('рынок','полная, без погоды','полная, среднее28'),('рынок','точное знание цен','полная'),('рынок','полная','правило'),('рынок','полная','один сценарий'),('рынок','правило','правило, среднее28'),('рынок','строка','отказ'),('твёрдая','полная','полная, среднее28'),('твёрдая','строка','отказ'),('твёрдая','строка','полная'),('твёрдая','строка, среднее28','отказ, среднее28'),('твёрдая+500','строка','отказ'),('рынок+500','строка','отказ'),('без резерва','полная','полная, среднее28'),('без резерва','полная','правило'),('без резерва','полная','один сценарий'),('без резерва','точное знание цен','полная')]
for pay,m1,m2 in D: print(f'   {pay:12s} {m1} − {m2}: все {f(*cmp(pay,m1,m2)[:2])}; 10 ч {f(*cmp(pay,m1,m2,sm)[:2])}; 40 ч {f(*cmp(pay,m1,m2,[(a,321) for a in A])[:2])}')
mo=np.array([d[:7] for d in dts]); n=sum(S[(a,N,'рынок','полная')]-S[(a,N,'рынок','полная, среднее28')] for a in A for N in NN); q=sum(S[(a,81,'твёрдая','строка')]-S[(a,81,'твёрдая','отказ')] for a in A)
print('польза прогноза по месяцам, тыс.:',' '.join(f'{m[5:]}:{n[mo==m].sum()/1e3:.0f}' for m in sorted(set(mo)))); print('вред лазейки по месяцам, тыс.:',' '.join(f'{m[5:]}:{q[mo==m].sum()/1e3:.0f}' for m in sorted(set(mo))))
