# Все числа раздела статьи о Швеции одним списком: python3 -I code/article_numbers.py > results/article_numbers.txt
import csv,glob,numpy as np,collections as C
A=('SE1','SE2','SE3','SE4'); T=295
def series(files):
    S=C.defaultdict(list); O=C.defaultdict(list); dt=[None]*T
    for f in files:
        for r in csv.DictReader(open(f)): k=(r['area'],int(r['days']),r['pay'],r['method']); S[k].append(float(r['profit'])); O[k].append(float(r['offer'])); dt[int(r['t'])-1]=r['date']
    return {k:np.array(v) for k,v in S.items()},{k:np.array(v) for k,v in O.items()},np.array(dt)
P,OP,dt=series([f'results/daily_test_{a}.csv' for a in A]); X,OX,_=series(sorted(glob.glob('results/part/ext_test_SE?_*.csv')))
def ci(n,d,W=7):
    rng=np.random.default_rng(1); ix=[np.arange(i,min(i+W,len(n))) for i in range(0,len(n),W)]; N=np.array([n[i].sum() for i in ix]); D=np.array([d[i].sum() for i in ix]); p=rng.integers(0,len(ix),(10000,len(ix))); b=100*N[p].sum(1)/D[p].sum(1); return f'{100*n.sum()/d.sum():.3f} [{np.percentile(b,2.5):.3f}; {np.percentile(b,97.5):.3f}]'
mon=np.array([d[5:7] for d in dt])
for nm,S in (('по плану',P),('горизонт +90',X)):
    for pay in ('твёрдая','рынок'):
        for ds in ((1,3,10),(30,120),(1,3,10,30,120)):
            n=sum(S[(a,d,pay,'строка')]-S[(a,d,pay,'отказ')] for a in A for d in ds); q=sum(S[(a,d,pay,'строка')] for a in A for d in ds)
            print(f'{nm}; {pay}; запас {ds}: {ci(n,q)}; блок 28: {ci(n,q,28)}; без последних 30 суток: {ci(n[:-30],q[:-30])}; последние сутки: {100*n[-1]/n.sum():.0f} % потери; ноябрь-декабрь {100*n[mon>="11"].sum()/n.sum():.0f} %; июнь-сентябрь {100*n[(mon>="06")&(mon<="09")].sum()/n.sum():.1f} %')
print('-- по плану, твёрдая цена, потеря к точному расчёту, %: отказ | строка')
for a in A: print(a,' '.join(f"{d}: {100*(1-P[(a,d,'твёрдая','отказ')].sum()/P[(a,d,'твёрдая','точное')].sum()):.2f} | {100*(1-P[(a,d,'твёрдая','строка')].sum()/P[(a,d,'твёрдая','точное')].sum()):.2f};" for d in (1,3,10,30,120)))
print('-- ноябрь и декабрь: цена к договору, плата за готовность, резерв точное→отказ при запасе 3')
for a in A:
    tr=[np.mean([float(r[f's{i}']) for i in range(1,7)]) for r in csv.DictReader(open(f'data/{a}_train.csv'))]; R=list(csv.DictReader(open(f'data/{a}_test.csv')))
    for m in ('11','12'):
        w=[i for i,r in enumerate(R) if r['date'][5:7]==m]; s=np.mean([np.mean([float(R[i][f's{z}']) for z in range(1,7)]) for i in w]); k=np.mean([float(R[i]['k']) for i in w]); q=[i for i in w if i<T-1]
        print(a,m,f"цена/договор {s/np.mean(tr):.2f}; готовность {k:.1f}; резерв {OP[(a,3,'твёрдая','точное')][q].mean():.0f}→{OP[(a,3,'твёрдая','отказ')][q].mean():.0f}")
print('-- непоставка, % вызванного: точное | отказ; штраф 500: потеря отказа | строки, %')
for a in A:
    for pay in ('1.0','рынок'):
        M={(int(r['days']),r['method']):r for r in csv.DictReader(open(f'results/sweep_test_{a}.csv')) if r['pay']==pay and float(r['ks'])==1}; F={(int(r['days']),r['method']):float(r['total']) for r in csv.DictReader(open(f'results/sweep_test_500_{a}.csv')) if r['pay']==pay and float(r['ks'])==1}
        sh=lambda d,m: 100*float(M[(d,m)]['short'])/max(1,float(M[(d,m)]['called']))
        print(a,'договор' if pay=='1.0' else 'рынок',' '.join(f"{d}: {sh(d,'точное'):.1f}|{sh(d,'отказ'):.1f};" for d in (1,3,10,30,120)),' штраф:',' '.join(f"{d}: {100*(1-F[(d,'отказ')]/F[(d,'точное')]):.1f}|{100*(1-F[(d,'строка')]/F[(d,'точное')]):.2f};" for d in (1,3,10,30,120)))
