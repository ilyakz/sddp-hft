# Проверки по ПЛАН.md: python3 -I code/stats.py
import csv,glob,math,numpy as np,collections as C,os
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); rng=np.random.default_rng(1); P={}
def tcdf(t,n):      # распределение Стьюдента численно
    x=np.linspace(-60,t,400001) if t>-60 else np.array([-60,-60.]); f=np.exp(math.lgamma((n+1)/2)-math.lgamma(n/2))/math.sqrt(n*math.pi)*(1+x*x/n)**(-(n+1)/2); return float(np.sum((f[1:]+f[:-1])/2*np.diff(x)))
def tq(n):
    a,b=0,20
    for _ in range(60):
        m=(a+b)/2; a,b=(m,b) if tcdf(m,n)<.975 else (a,m)
    return a
# --- Германия
def germany(f):
    D=C.defaultdict(lambda:C.defaultdict(float)); O=C.defaultdict(dict)
    for r in csv.DictReader(open(f)): D[r['model']][r['week']]+=float(r['actual']); O[(r['week'],r['product'])][r['model']]=r
    W=sorted(D['точное']); return W,{m:np.array([D[m][w] for w in W]) for m in D},O
def block(n,d,B=4):
    ix=[np.arange(i,min(i+B,len(n))) for i in range(0,len(n),B)]; N=np.array([n[i].sum() for i in ix]); Q=np.array([d[i].sum() for i in ix]); p=rng.integers(0,len(ix),(10000,len(ix))); b=100*N[p].sum(1)/Q[p].sum(1); return 100*n.sum()/d.sum(),np.percentile(b,[2.5,97.5]),b
for f in sorted(glob.glob(f'{R}/results/test_K*.csv')):
    W,D,O=germany(f); nm=os.path.basename(f)[5:-4]; e=D['точное']; print(f'Германия {nm}: недель {len(W)}, прибыль точной {e.mean()/1e3:.1f} тыс. евро в неделю, не принято {np.mean([o["точное"]["ok"]=="0" for o in O.values()]):.3f}')
    for m in ('отказ','строка','слой','оболочка'):
        v,c,b=block(e-D[m],e); print(f'   {m}: потеря {v:.3f} [{c[0]:.3f}; {c[1]:.3f}] %; решение другое в {sum(o[m]["actual"]!=o["точное"]["actual"] for o in O.values())} из {len(O)}')
        if nm=='K13_V100_lp1' and m=='отказ': P['А1']=(1+np.sum(b>=1))/10001
    g=[(float(o['отказ']['promise'])-float(o['отказ']['expected']))/max(1,float(o['точное']['promise']))*100 for o in O.values()]; print(f'   цена опциона, % обещания: медиана {np.median(g):.3f}, 95-й процентиль {np.percentile(g,95):.2f}, наибольшая {max(g):.1f}')
# --- Дания
H={}
for f in sorted(glob.glob(f'{R}/results/part/hist_*.csv')):
    for r in csv.DictReader(open(f)): H[(r['area'],int(r['N']),int(r['year']),r['pay'],r['method'])]=r
Y=range(2009,2023); A=('DK1','DK2'); NN=(81,321); T=lambda a,n,y,p,m: float(H[(a,n,y,p,m)]['total'])
if all((a,n,y,'твёрдая','правило 0') in H for a in A for n in NN for y in Y):
    def rule(a,n,y): return max(('правило 50','правило 0'),key=lambda m:T(a,n,y-1,'рынок',m))
    def yearly(fn): return np.array([np.mean([fn(a,n,y) for a in A for n in NN]) for y in Y])
    def test(k,name,x,c,s):     # s=+1: среднее больше c; -1: меньше c
        m=x.mean(); se=x.std(ddof=1)/math.sqrt(len(x)); t=(m-c)/se; P[k]=1-tcdf(t,len(x)-1) if s>0 else tcdf(t,len(x)-1); q=tq(len(x)-1)*se; print(f'{k}. {name}: {m:.2f} [{m-q:.2f}; {m+q:.2f}] %, медиана {np.median(x):.2f}, лет с «верным» знаком {int((x>c).sum() if s>0 else (x<c).sum())} из {len(x)}, p = {P[k]:.5f}\n     по годам: '+' '.join(f'{y%100:02d}:{v:.1f}' for y,v in zip(Y,x)))
    loss=lambda p,m,ref: (lambda a,n,y: 100*(1-T(a,n,y,p,m)/T(a,n,y,p,ref)))
    test('Б1','твёрдая цена, отказ против строки, потеря > 0',yearly(loss('твёрдая','отказ','строка')),0,1); test('Б2','цена рынка, отказ против строки, потеря < 1',yearly(loss('рынок','отказ','строка')),1,-1); test('Б3','твёрдая цена, строка против точной, потеря < 0,5',yearly(loss('твёрдая','строка','точное')),.5,-1)
    test('Б5','цена рынка, многошаговая модель против правила, выигрыш > 0',yearly(lambda a,n,y: 100*(T(a,n,y,'рынок','точное')/T(a,n,y,'рынок',rule(a,n,y))-1)),0,1)
    op=lambda a,n,y: float(H[(a,n,y,'твёрдая','отказ')]['option_price']); harm=lambda a,n,y: T(a,n,y,'твёрдая','строка')-T(a,n,y,'твёрдая','отказ')
    o=np.array([[np.mean([op(a,n,y) for n in NN]) for a in A] for y in Y]); h=np.array([[np.mean([harm(a,n,y) for n in NN]) for a in A] for y in Y]); rk=lambda v: np.argsort(np.argsort(v.ravel())).astype(float); sp=lambda u,v: np.corrcoef(rk(u),rk(v))[0,1]
    s=sp(o,h); pm=[sp(o[rng.permutation(len(o))],h) for _ in range(10000)]; P['Б4']=(1+np.sum(np.array(pm)>=s))/10001; print(f'Б4. ранговая корреляция цены опциона и вреда по 28 парам: {s:.3f}, p = {P["Б4"]:.5f}; обычная {np.corrcoef(o.ravel(),h.ravel())[0,1]:.3f}; вред не больше цены опциона в {int((h<=o).sum())} из 28; отношение суммы {h.sum()/o.sum():.2f}')
    print('Описательно, твёрдая цена. Потеря отказа против строки, %, и прибыль, млн крон: строка / отказ / без резерва (правило 0) / договор и рынок')
    for a in A:
        for n in NN: print(' ',a,'10 ч' if n==81 else '40 ч',' '.join(f"{y%100:02d}:{loss('твёрдая','отказ','строка')(a,n,y):.0f}" for y in Y),'| средняя',round(np.mean([loss('твёрдая','отказ','строка')(a,n,y) for y in Y]),1),'| сумма',round(100*(1-sum(T(a,n,y,'твёрдая','отказ') for y in Y)/sum(T(a,n,y,'твёрдая','строка') for y in Y)),1))
    print('  отношение цены рынка к договору',' '.join(f"{y%100:02d}:{np.mean([float(H[(a,81,y,'твёрдая','точное')]['mean_price'])/float(H[(a,81,y,'твёрдая','точное')]['contract']) for a in A]):.2f}" for y in Y))
    print('  плата за готовность, крон',' '.join(f"{y%100:02d}:{np.mean([float(H[(a,81,y,'твёрдая','точное')]['mean_cap']) for a in A]):.0f}" for y in Y))
    print('  сумма за все годы, %: твёрдая',round(100*(1-sum(T(a,n,y,'твёрдая','отказ') for a in A for n in NN for y in Y)/sum(T(a,n,y,'твёрдая','строка') for a in A for n in NN for y in Y)),2),'; рынок',round(100*(1-sum(T(a,n,y,'рынок','отказ') for a in A for n in NN for y in Y)/sum(T(a,n,y,'рынок','строка') for a in A for n in NN for y in Y)),2),'; модель против правила',round(100*(sum(T(a,n,y,'рынок','точное') for a in A for n in NN for y in Y)/sum(T(a,n,y,'рынок',rule(a,n,y)) for a in A for n in NN for y in Y)-1),2))
    k=sorted(P,key=P.get); m=0; print('p с поправкой Холма:',end=' ')
    for i,x in enumerate(k): m=max(m,min(1,(len(k)-i)*P[x])); print(f'{x}: {m:.5f}',end='; ')
    print()
else: print('Дания ещё считается')
