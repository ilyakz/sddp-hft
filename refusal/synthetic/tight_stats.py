import csv,glob,collections,numpy as np
D=collections.defaultdict(dict); P=collections.defaultdict(dict); mr=0
def rd(pat,pre=''):
    global mr
    for f in glob.glob(pat):
        for r in csv.DictReader(open(f)): k=(float(r['gamma']),pre+r['method']); D[k][int(r['seed'])]=float(r['exact']); P[k][int(r['seed'])]=float(r['promise']); mr=max(mr,float(r.get('maxroom') or 0))
rd('results/breaks_3001_?.csv','старый:'); rd('results/tight_3001_?.csv'); G=(0.0,.5,1.0,2.0); arr=lambda k,X=D: np.array([X[k][s] for s in sorted(X[k])])
print('наибольшая комната за все задачи',mr,'; изломы совпали с прежним прогоном:',all(abs(arr((g,'изломы'))-arr((g,'старый:изломы'))).max()<1e-3 for g in G))
for m in ('оболочка тесная','один слой тесный','слои 25','изломы','старый:оболочка','старый:один слой','старый:слои 50','старый:отказ'): print(f'{m:22s}'+'  '.join(f'{arr((g,m)).mean():8.2f}/{arr((g,m),P).mean():7.2f}' for g in G))
for b in ('оболочка тесная','один слой тесный','слои 25'):
    for g in G: d=arr((g,'изломы'))-arr((g,b)); h=1.972*d.std(ddof=1)/len(d)**.5; print(f'изломы − {b}, γ={g}: {d.mean():+.2f} [{d.mean()-h:.2f}; {d.mean()+h:.2f}]')
for g in G: d=arr((g,'оболочка тесная'))-arr((g,'старый:отказ')); h=1.972*d.std(ddof=1)/len(d)**.5; print(f'оболочка тесная − отказ, γ={g}: {d.mean():+.2f} [{d.mean()-h:.2f}; {d.mean()+h:.2f}]')
