"""Описание дней: ход цены, объём сделок и цена остатка по лучшему правилу (функция ценности) — по файлам value_*.csv и лентам."""
import csv, glob, gzip, numpy as np
from pathlib import Path
R=str(Path(__file__).resolve().parents[1])+'/'
for m in range(5,13):
    day=f'2026-{m:02d}-01'; p=R+(f'bin/btc_{day}.bin.gz' if m<11 else f'../code/btc26/btc_{day}.bin.gz')
    b=gzip.open(p).read(); n,_,us0=np.frombuffer(b,np.int64,3,4); q=28; c=[]
    for t in ['u4','i1','i1','i4','i4','i4','i4']: c.append(np.frombuffer(b,t,n,q)); q+=n*int(t[1])
    t=(us0+np.cumsum(c[0].astype(np.int64)))/1e6; mid=(2*np.cumsum(c[5].astype(np.int64))+c[6])/2; i=np.searchsorted(t,np.arange(0,86400,5)); i=i[i<n]
    r=np.diff(np.log(mid[i])); mo=c[1]==1; h=np.bincount((t[mo]//900).astype(int),c[4][mo],96)
    v={(int(x['n']),float(x['q'])):float(x['cost_bp']) for f in glob.glob(R+f'results/value_{day}_?.csv') for x in csv.DictReader(open(f))}
    print(day,f'цена {mid[0]/2:.0f}  разброс за сутки {100*r.std()*np.sqrt(17280):.1f}%  объём за 15 мин, медиана {np.median(h):.0f} лотов ', '  остаток 1000 лотов: 15 мин {:.2f}, 2 мин {:.2f}, 30 с {:.2f}, сразу {:.2f} б.п.'.format(*(v[k,1000.0] for k in (900,120,30,0))) if v else '')
