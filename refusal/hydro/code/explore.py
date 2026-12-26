# Обзор обучающего года (март 2025 – февраль 2026). Проверочный период не читает.
import csv,glob,collections as C,numpy as np,os
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); f=lambda s: float(s.replace(',','.')) if s not in('',None) else np.nan
eam=C.defaultdict(dict); cm=C.defaultdict(dict); es=C.defaultdict(dict)
M=[f'2025-{m:02d}' for m in range(3,13)]+['2026-01','2026-02']
for m in M:
    for r in csv.DictReader(open(f'{R}/data/mimer/eam_{m}.csv',encoding='utf-8-sig'),delimiter=';'):
        if r.get('Elområde') and r['Elområde'][:2]=='SN': eam[r['Elområde'].replace('SN','SE')][r['Period']]=(f(r['mFRR Upp Volym SA (MW)']),f(r['mFRR Upp Volym DA (MW)']),f(r['mFRR Upp Pris']))
    for r in csv.DictReader(open(f'{R}/data/mimer/cm_{m}.csv',encoding='utf-8-sig'),delimiter=';'):
        if r.get('Elområde') and r['Elområde'][:2]=='SN': cm[r['Elområde'].replace('SN','SE')][r['Period']]=(f(r['mFRR Upp Pris (EUR/MW)']),f(r['mFRR Upp Volym (MW)']))
    for a in ('SE1','SE2','SE3','SE4'):
        for r in csv.DictReader(open(f'{R}/data/esett/{a}_{m}.csv')): es[a][r['local'][:16].replace('T',' ')]=(f(r['imb']),f(r['diff']),f(r['up']),f(r['down']),f(r['dir']))
if __name__=='__main__':
    for a in ('SE1','SE2','SE3','SE4'):
        E=eam[a]; k=[t for t in E if t in es[a]]; x=np.array([sum(v for v in E[t][:2] if v==v) for t in k]); pu=np.array([E[t][2] for t in k]); s=np.array([es[a][t][0]-es[a][t][1] for t in k])
        on=x>0; d=C.defaultdict(float)
        for t,v in zip(k,x): d[t[:10]]+=v/4
        dv=np.array(list(d.values())); c=np.array([v[0] for v in cm[a].values()])
        print(f'{a}: четвертей {len(k)}, вызов вверх {on.mean():.3f}; МВт при вызове p50/p90/макс {np.percentile(x[on],50):.0f}/{np.percentile(x[on],90):.0f}/{x.max():.0f}; спот ср {np.nanmean(s):.1f}, спот при вызове {np.nanmean(s[on]):.1f}, цена вверх при вызове {np.nanmean(pu[on]):.1f} (медиана {np.nanmedian(pu[on]):.1f}); доля вызовов с ценой<спота {np.nanmean(pu[on]<s[on]-.01):.3f}; МВтч/день ср {dv.mean():.0f} макс {dv.max():.0f}; плата за готовность ср {np.nanmean(c):.2f} медиана {np.nanmedian(c):.2f}; пропуски спота {np.isnan(s).sum()}; часы без cm {8760-len(c)}')
        print('   corr(вызов МВт, спот)',np.round(np.corrcoef(x[~np.isnan(s)],s[~np.isnan(s)])[0,1],3))
