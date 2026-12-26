# Признак до торговли и настоящий вред по дням: python3 -I crit.py папка
import csv,glob,sys,collections as C,numpy as np
D=C.defaultdict(lambda:np.zeros(7))
for f in glob.glob(sys.argv[1]+'/*.csv'):
    for r in csv.DictReader(open(f)):
        if r['kind']=='осн': D[(r['H'],r['rule'],r['close'],r['fee'],r['model'],r['inst'],r['day'])]+=np.array([float(r[k]) for k in('windows','profit','posted','filled','promise','option','replay')])
rk=lambda x: np.argsort(np.argsort(x)).astype(float)
for k in sorted({q[:4] for q in D}):
    ds=sorted({q[5:] for q in D if q[:4]==k}); g=lambda m,d,z: D[(*k,m,*d)][z]/D[(*k,'всегда',*d)][0]
    har=np.array([g('строка',d,1)-g('отказ',d,1) for d in ds]); opt=np.array([g('отказ',d,5) for d in ds]); rep=np.array([-g('отказ',d,6)+g('строка',d,6) for d in ds]); ref=np.array([g('отказ',d,1) for d in ds]); row=np.array([g('строка',d,1) for d in ds]); pr=np.array([g('отказ',d,4) for d in ds])
    print(*k,len(ds),f'отказ {ref.mean():7.2f} (обещано {pr.mean():6.2f}) строка {row.mean():6.2f} исп {np.mean([g("строка",d,3) for d in ds]):.2f} | вред {har.mean():6.2f}, цена опциона {opt.mean():6.2f}, ранг.корр {np.corrcoef(rk(har),rk(opt))[0,1]:.2f}, доля вред<=цены {np.mean(har<=opt):.2f} | проигрыш на сценариях {rep.mean():6.2f}, ранг {np.corrcoef(rk(har),rk(rep))[0,1]:.2f}, лин {np.corrcoef(har,rep)[0,1]:.2f}')
