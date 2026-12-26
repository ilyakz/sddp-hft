import csv,glob,collections,numpy as np
D=collections.defaultdict(dict); P=collections.defaultdict(dict); V=collections.defaultdict(list)
for f in glob.glob('results/adverse_2001_?.csv'):
    for r in csv.DictReader(open(f)): k=(float(r['gamma']),r['method']); D[k][int(r['seed'])]=float(r['exact']); P[k][int(r['seed'])]=float(r['promise']); V[k].append(float(r['volume']))
M=['один слой','слои 50','отказ','оболочка']; n=len(D[0.0,M[0]]); print('задач',n); print('γ      '+''.join(f'{m:>24s}' for m in M)+'    отказ − слои 50 (95%)'); print('       '+'   точная обещано объём'*4)
for g in sorted({k[0] for k in D}):
    d=np.array([D[g,'отказ'][s]-D[g,'слои 50'][s] for s in D[g,'отказ']]); h=1.972*d.std(ddof=1)/n**.5
    print(f'{g:4.2f}   '+''.join(f'  {np.mean(list(D[g,m].values())):7.1f} {np.mean(list(P[g,m].values())):7.1f} {np.mean(V[g,m]):6.0f}' for m in M)+f'   {d.mean():+7.1f} [{d.mean()-h:.1f}; {d.mean()+h:.1f}]')
