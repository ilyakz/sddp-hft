# Данные для вариантов после рецензии: пятая часть вызовов и дни закупки резерва. python3 -I code/prep_variants.py
import json,datetime as dt,numpy as np
import os; R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); D0=dt.date(2007,1,1); n=(dt.date(2022,12,31)-D0).days+1
def last_sun(y,m): d=dt.date(y,m,31); return d-dt.timedelta((d.weekday()+1)%7)
OFF={y:(dt.datetime.combine(last_sun(y,3),dt.time(1)),dt.datetime.combine(last_sun(y,10),dt.time(1))) for y in range(1999,2025)}
def loc(h): u=dt.datetime.strptime(h[:13],'%Y-%m-%dT%H'); a,b=OFF[u.year]; l=u+dt.timedelta(hours=2 if a<=u<b else 1); return (l.date()-D0).days,l.hour
A=('DK1','DK2'); X={a:np.zeros((n,24)) for a in A}; U={a:np.full((n,24),np.nan) for a in A}
for f in ('dk_a','dk_b'):
    for r in json.load(open(f'{R}/data/eds/{f}.json'))['records']:
        d,h=loc(r['HourUTC'])
        if 0<=d<n: X[r['PriceArea']][d,h]=max(0,r['mFRRUpActBal'] or 0)/5; U[r['PriceArea']][d,h]=np.nan if r['BalancingPowerPriceUpDKK'] is None else r['BalancingPowerPriceUpDKK']
for a in A:
    p=np.loadtxt(f'{R}/data/hist_{a}_price.csv',delimiter=','); G=np.loadtxt(f'{R}/data/hist_{a}_call.csv',delimiter=','); u=np.where(np.isnan(U[a]),p,U[a]); C=np.zeros((n,24,9))
    for i,v in enumerate((12.5,25,37.5,50)): C[:,:,i]=np.minimum(v,X[a]); C[:,:,4+i]=C[:,:,i]*u
    C[:,:,8]=np.minimum(X[a],50); np.savetxt(f'{R}/data/hist5_{a}_call.csv',np.column_stack([G[:,:2],C.reshape(n,-1)]),fmt='%.3f',delimiter=',')
    b=np.zeros(n); c=np.zeros(n)
    for r in json.load(open(f'{R}/data/eds/cap{a[2]}.json'))['records']:
        d,h=loc(r['HourUTC'])
        if 0<=d<n and r['mFRR_UpPurchased'] is not None: b[d]+=r['mFRR_UpPurchased']; c[d]+=1
    b/=np.maximum(c,1); np.savetxt(f'{R}/data/hist_{a}_bought.csv',b,fmt='%.2f'); yr=np.array([(D0+dt.timedelta(d)).year for d in range(n)]); print(a,'доля дней с покупкой >=50 МВт',' '.join(f'{y%100:02d}:{(b[yr==y]>=50).mean():.2f}' for y in range(2009,2023)))
