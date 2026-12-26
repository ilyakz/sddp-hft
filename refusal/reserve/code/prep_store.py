# Дания 2007–2022 в формате накопителя (forecast/code/store.jl), деньги в кронах. python3 -I code/prep_store.py
import json,os,datetime as dt,numpy as np
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); E=f'{R}/data/eds'; D0=dt.date(2007,1,1); D1=dt.date(2022,12,31); n=(D1-D0).days+1
def last_sun(y,m): d=dt.date(y,m,31); return d-dt.timedelta((d.weekday()+1)%7)
OFF={y:(dt.datetime.combine(last_sun(y,3),dt.time(1)),dt.datetime.combine(last_sun(y,10),dt.time(1))) for y in range(1999,2025)}
def loc(h):
    u=dt.datetime.strptime(h[:13],'%Y-%m-%dT%H'); a,b=OFF[u.year]; l=u+dt.timedelta(hours=2 if a<=u<b else 1); return (l.date()-D0).days,l.hour
A=('DK1','DK2'); P={a:np.full((n,24),np.nan) for a in A}; X={a:np.full((n,24),np.nan) for a in A}; U={a:np.full((n,24),np.nan) for a in A}; K={a:np.full((n,24),np.nan) for a in A}
for r in json.load(open(f'{E}/spot.json'))['records']:
    d,h=loc(r['HourUTC'])
    if 0<=d<n and r['SpotPriceDKK'] is not None: P[r['PriceArea']][d,h]=r['SpotPriceDKK']
for f in ('dk_a','dk_b'):
    for r in json.load(open(f'{E}/{f}.json'))['records']:
        d,h=loc(r['HourUTC'])
        if 0<=d<n and r['mFRRUpActBal'] is not None: X[r['PriceArea']][d,h]=max(0,r['mFRRUpActBal']); U[r['PriceArea']][d,h]=np.nan if r['BalancingPowerPriceUpDKK'] is None else r['BalancingPowerPriceUpDKK']
for a in A:
    for r in json.load(open(f'{E}/cap{a[2]}.json'))['records']:
        d,h=loc(r['HourUTC'])
        if 0<=d<n and r['mFRR_UpPriceDKK'] is not None: K[a][d,h]=r['mFRR_UpPriceDKK']
    p=P[a]
    for d in range(n):              # час, пропавший при переводе часов
        for h in range(24):
            if np.isnan(p[d,h]) and 0<h<23: p[d,h]=np.nanmean([p[d,h-1],p[d,h+1]]) if not np.isnan([p[d,h-1],p[d,h+1]]).all() else np.nan
    wk=np.array([(D0+dt.timedelta(d)).weekday()>=5 for d in range(n)]); cl=np.full((n,6,24),-9999.)
    for d in range(28,n):
        for k in range(6):
            w=(D0+dt.timedelta(d+k)).weekday()>=5; I=[i for i in range(d-28,d) if wk[i]==w]; cl[d,k]=np.nanmean(p[I],0)      # только цены до D-1
    x=np.nan_to_num(X[a]); u=np.where(np.isnan(U[a]),p,U[a]); C=np.zeros((n,24,9))
    for i,v in enumerate((12.5,25,37.5,50)): C[:,:,i]=np.minimum(v,x); C[:,:,4+i]=C[:,:,i]*u
    C[:,:,8]=np.minimum(x,50); ok=((~np.isnan(X[a])).sum(1)>=22)&(~np.isnan(p)).all(1); k=np.nan_to_num(np.nanmean(np.where(np.isnan(K[a]),np.nan,K[a]),1)) if True else 0
    for nm,M in (('price',np.nan_to_num(p,nan=-9999)),('cl',cl.reshape(n,-1)),('call',np.column_stack([ok*1.,k,C.reshape(n,-1)]))): np.savetxt(f'{R}/data/hist_{a}_{nm}.csv',M,fmt='%.3f',delimiter=',')
    yr=np.array([(D0+dt.timedelta(d)).year for d in range(n)]); print(a,' '.join(f'{y}: негодных {int((~ok[yr==y]).sum())}' for y in range(2007,2023)))
