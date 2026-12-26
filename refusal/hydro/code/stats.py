# Главные проверки по ПЛАН.md: python3 -I code/stats.py train|test
import csv,sys,os,numpy as np,collections as C
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); part=sys.argv[1]; D=C.defaultdict(dict); O=C.defaultdict(list)
for a in ('SE1','SE2','SE3','SE4'):
    for r in csv.DictReader(open(f'{R}/results/daily_{part}_{a}.csv')): D[(a,int(r['days']),r['pay'],r['method'])][int(r['t'])]=float(r['profit']); O[(a,int(r['days']),r['pay'],r['method'])].append(float(r['offer']))
S={k:np.array([v[t] for t in sorted(v)]) for k,v in D.items()}; T=min(len(v) for v in S.values()); A=('SE1','SE2','SE3','SE4'); B=10000; W=7
rng=np.random.default_rng(1); nb=-(-T//W); idx=[np.arange(i*W,min((i+1)*W,T)) for i in range(nb)]; pick=rng.integers(0,nb,(B,nb))
def boot(num,den):
    n=np.array([num[i].sum() for i in idx]); d=np.array([den[i].sum() for i in idx]); return 100*n[pick].sum(1)/d[pick].sum(1),100*num.sum()/den.sum()
def pool(days,pay,m1='строка',m2='отказ'):
    num=sum(S[(a,d,pay,m1)][:T]-S[(a,d,pay,m2)][:T] for a in A for d in days); den=sum(S[(a,d,pay,m1)][:T] for a in A for d in days); return boot(num,den)
print(f'{part}: суток {T}, недельных блоков {nb}. Потеря права отказа против одной строки, % прибыли одной строки')
H=[('1. твёрдая цена, запас 1–10 сут: потеря > 0',(1,3,10),'твёрдая',0,+1),('2. твёрдая цена, запас 30–120 сут: потеря < 1',(30,120),'твёрдая',1,-1),('3. цена рынка, все запасы: потеря < 1',(1,3,10,30,120),'рынок',1,-1)]
P=[]
for n,d,p,c,s in H:
    b,e=boot0=pool(d,p); pv=(1+np.sum(b<=c if s>0 else b>=c))/(B+1); P.append(pv); print(f'{n}: {e:.3f} [{np.percentile(b,2.5):.3f}; {np.percentile(b,97.5):.3f}], p = {pv:.4f}')
o=np.argsort(P); adj=np.zeros(3); m=0
for r,i in enumerate(o): m=max(m,min(1,(3-r)*P[i])); adj[i]=m
print('p с поправкой Холма:',np.round(adj,4))
for p in ('твёрдая','рынок'):
    print('--',p,'| потеря к точному расчёту, %: отказ / одна строка / один слой; резерв точное→отказ')
    for a in A:
        o=[]
        for d in (1,3,10,30,120):
            e=S[(a,d,p,'точное')].sum(); l=lambda m:100*(1-S[(a,d,p,m)].sum()/e); o.append(f"{l('отказ'):6.2f}/{l('строка'):5.2f}/{l('слой'):5.2f} ({np.mean(O[(a,d,p,'точное')]):4.1f}→{np.mean(O[(a,d,p,'отказ')]):4.1f})")
        print('  ',a,' | '.join(o))
    for d in (1,3,10,30,120): b,e=pool((d,),p); print(f'   запас {d:3d} сут, все районы: отказ против строки {e:.2f} [{np.percentile(b,2.5):.2f}; {np.percentile(b,97.5):.2f}]')
