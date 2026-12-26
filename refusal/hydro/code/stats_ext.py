# Статистика продлённого расчёта: python3 -I code/stats_ext.py
import csv,glob,numpy as np,collections as C
A=('SE1','SE2','SE3','SE4'); rng=np.random.default_rng(1)
for part in ('test','train'):
    S=C.defaultdict(list); dt={}
    for f in sorted(glob.glob(f'results/part/ext_{part}_SE?_*.csv')):
        if f.endswith('_3.csv'): continue        # пробный запуск
        for r in csv.DictReader(open(f)): S[(r['area'],int(r['days']),r['pay'],r['method'])].append(float(r['profit'])); dt[int(r['t'])]=r['date'][:7]
    S={k:np.array(v) for k,v in S.items()}; T=max(dt); mon=np.array([dt[t] for t in range(1,T+1)])
    def ci(n,d,W=7):
        ix=[np.arange(i,min(i+W,T)) for i in range(0,T,W)]; N=np.array([n[i].sum() for i in ix]); D=np.array([d[i].sum() for i in ix]); p=rng.integers(0,len(ix),(10000,len(ix))); b=100*N[p].sum(1)/D[p].sum(1); return f'{100*n.sum()/d.sum():.3f} [{np.percentile(b,2.5):.3f}; {np.percentile(b,97.5):.3f}]'
    print('==',part,T)
    for pay in ('твёрдая','рынок'):
        for ds in ((1,),(3,),(10,),(1,3,10),(30,),(120,),(30,120)):
            if not all((a,d,pay,'отказ') in S for a in A for d in ds): continue
            n=sum(S[(a,d,pay,'строка')]-S[(a,d,pay,'отказ')] for a in A for d in ds); d0=sum(S[(a,d,pay,'строка')] for a in A for d in ds); x=f'{pay} запас {ds}: блок 7: {ci(n,d0)}; блок 28: {ci(n,d0,28)}'
            if ds==(1,3,10): x+='\n     по месяцам, %: '+' '.join(f'{m[5:]}:{100*n[mon==m].sum()/d0[mon==m].sum():.2f}' for m in sorted(set(mon)))
            print(x)
    for a in A: print(a,' '.join(f"{d}: {100*(1-S[(a,d,'твёрдая','отказ')].sum()/S[(a,d,'твёрдая','точное')].sum()):.2f}/{100*(1-S[(a,d,'твёрдая','строка')].sum()/S[(a,d,'твёрдая','точное')].sum()):.2f}" for d in (1,3,10,30,120) if (a,d,'твёрдая','отказ') in S))
