# Доля возможного выигрыша и вред лазейки в процентах прибыли одной строки; разведка extra.jl. python3 -I code/shares.py
import csv,os,numpy as np,collections as C
S=C.defaultdict(float); g=lambda pay,m,N=None: sum(v for k,v in S.items() if k[2]==pay and k[3]==m and (N is None or k[1]==N))
for a in('DK1','DK2'):
    for N in(81,321):
        for r in csv.DictReader(open(f'results/daily_test_{a}_{N}.csv')): S[(a,N,r['pay'],r['method'])]+=float(r['profit'])/1e6
for N in(81,321,None):
    x=[]
    for pay in ('рынок','без резерва'): f,c,o=g(pay,'полная',N),g(pay,'полная, среднее28',N),g(pay,'точное знание цен',N); x.append(100*(f-c)/(o-c))
    print({81:'10 ч',321:'40 ч',None:'оба'}[N],f'| прогноз даёт от возможного: рынок {x[0]:.0f} %, без резерва {x[1]:.0f} % | твёрдая цена: вред лазейки {100*(1-g("твёрдая","отказ",N)/g("твёрдая","строка",N)):.1f} % прибыли строки; отказ {g("твёрдая","отказ",N):.2f}, совсем без резерва {g("без резерва","полная",N):.2f}, строка {g("твёрдая","строка",N):.2f} млн')
E=C.defaultdict(list)
for a in('DK1','DK2'):
    for N in(81,321):
        f=f'results/extra_{a}_{N}.csv'
        if os.path.exists(f):
            for r in csv.DictReader(open(f)): E[(N,r['pay'],r['method'],a)].append((float(r['profit']),float(r['v'])))
if len(E)==24:
    A=lambda N,p,m: sum(np.array(E[(N,p,m,a)])[:,0] for a in('DK1','DK2')); V=lambda N,p,m: np.mean([np.array(E[(N,p,m,a)])[:,1] for a in('DK1','DK2')])
    def ci(n,d,W=14):
        ix=[np.arange(i,min(i+W,len(n))) for i in range(0,len(n),W)]; p=np.random.default_rng(1).integers(0,len(ix),(10000,len(ix))); x=np.array([n[i].sum() for i in ix]); y=np.array([d[i].sum() for i in ix]); b=100*x[p].sum(1)/y[p].sum(1); return f'{100*n.sum()/d.sum():.2f} [{np.percentile(b,2.5):.2f}; {np.percentile(b,97.5):.2f}]'
    for N in(81,321): s,o,c,h=A(N,'свежая','строка'),A(N,'свежая','отказ'),A(N,'рынок','среднее28'),A(N,'рынок','чужой прогноз'); print({81:'10 ч',321:'40 ч'}[N],'свежая договорная цена: вред лазейки, % прибыли строки',ci(s-o,s),f'резерв строка→отказ {V(N,"свежая","строка"):.1f}→{V(N,"свежая","отказ"):.1f}; прогноз, выпущенный 14 суток назад, против среднего за 28 сут',ci(h-c,c),'; настоящий',ci(A(N,'рынок','полная')-c,c))
