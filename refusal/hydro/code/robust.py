# Описательно: длинные блоки, без последних недель, вклад остатка воды, связь потери с разрывом цен
import csv,numpy as np,collections as C
A=('SE1','SE2','SE3','SE4'); P=C.defaultdict(dict); Rr={}; V={}
for a in A:
    for r in csv.DictReader(open(f'results/daily_test_{a}.csv')):
        if r['pay']=='твёрдая' and r['method'] in('строка','отказ','точное'): k=(a,int(r['days']),r['method']); P[k][int(r['t'])]=float(r['profit']); Rr[(k,int(r['t']))]=float(r['R']); V[(k,int(r['t']))]=float(r['offer'])
S={k:np.array([v[t] for t in sorted(v)]) for k,v in P.items()}; T=295; rng=np.random.default_rng(1)
def ci(n,d,W):
    ix=[np.arange(i,min(i+W,len(n))) for i in range(0,len(n),W)]; N=np.array([n[i].sum() for i in ix]); D=np.array([d[i].sum() for i in ix]); p=rng.integers(0,len(ix),(10000,len(ix))); b=100*N[p].sum(1)/D[p].sum(1); return f'{100*n.sum()/d.sum():.3f} [{np.percentile(b,2.5):.3f}; {np.percentile(b,97.5):.3f}], доля повторов с потерей ≤0: {np.mean(b<=0):.4f}'
for ds,nm in (((1,3,10),'запас 1–10'),((30,120),'запас 30–120')):
    n=sum(S[(a,d,'строка')]-S[(a,d,'отказ')] for a in A for d in ds); d0=sum(S[(a,d,'строка')] for a in A for d in ds)
    print(nm); [print(f'  блок {W} сут:',ci(n,d0,W)) for W in (7,14,28,42)]
    for cut in (14,30): print(f'  без последних {cut} сут:',ci(n[:-cut],d0[:-cut],7))
    print('  последние сутки, тыс. евро:',round(n[-1]/1e3),'из',round(n.sum()/1e3))
for a in A:
    rows=list(csv.DictReader(open(f'data/{a}_test.csv'))); sp=np.array([sum(float(r[f's{i}']) for i in range(1,7))/6 for r in rows]); tr=list(csv.DictReader(open(f'data/{a}_train.csv'))); pi=np.mean([sum(float(r[f's{i}']) for i in range(1,7))/6 for r in tr])
    n=sum(S[(a,d,'строка')]-S[(a,d,'отказ')] for d in (1,3,10)); hi=sp>1.5*pi; print(a,f'твёрдая цена {pi:.0f}; потеря в дни, когда обычная цена выше её в 1,5 раза ({hi.sum()} сут): {n[hi].sum()/1e3:.0f} тыс., в остальные: {n[~hi].sum()/1e3:.0f} тыс.')
    mo=C.defaultdict(lambda:[[],[]])
    for t,r in enumerate(rows,1):
        for z,m in enumerate(('точное','отказ')): mo[r['date'][5:7]][z].append(V[((a,3,m),t)])
    print('   резерв точное→отказ по месяцам, запас 3:',' '.join(f'{m}:{np.mean(x):.0f}→{np.mean(y):.0f}' for m,(x,y) in sorted(mo.items())))
