# Второй способ: прибыль года по сырым файлам и записанным решениям, без store.jl и prep_store.py. python3 -I code/check_py.py РАЙОН ЗАПАС ГОД
import json,csv,sys,math,collections as C,zoneinfo,datetime as dt,numpy as np
a,N,y=sys.argv[1],int(sys.argv[2]),int(sys.argv[3]); import os; R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); Z=zoneinfo.ZoneInfo('Europe/Copenhagen'); e=math.sqrt(.85)
def L(h): t=dt.datetime.fromisoformat(h[:19]).replace(tzinfo=dt.timezone.utc).astimezone(Z); return t.date().isoformat(),t.hour
P={};X={};K=C.defaultdict(list)
for r in json.load(open(f'{R}/data/eds/spot.json'))['records']:
    if r['PriceArea']==a and str(y-1)<=r['HourUTC'][:4]<=str(y+1) or (r['PriceArea']==a and r['HourUTC'][:4]==str(y-2) and r['HourUTC'][5:7]=='12'): P[L(r['HourUTC'])]=r['SpotPriceDKK']
for r in json.load(open(f"{R}/data/eds/{'dk_a' if y<2013 else 'dk_b'}.json"))['records']:
    if r['PriceArea']==a and r['HourUTC'][:4] in (str(y),str(y-1)): X[L(r['HourUTC'])]=(max(0,r['mFRRUpActBal'] or 0),r['BalancingPowerPriceUpDKK'])
for r in json.load(open(f'{R}/data/eds/cap{a[2]}.json'))['records']:
    if r['HourUTC'][:4] in (str(y),str(y-1)) and r['mFRR_UpPriceDKK'] is not None: K[L(r['HourUTC'])[0]].append(r['mFRR_UpPriceDKK'])
def p(d,h): return P[(d,h)] if (d,h) in P else (P[(d,h-1)]+P[(d,h+1)])/2
days=[(dt.date(y-1,1,1)+dt.timedelta(i)).isoformat() for i in range((dt.date(y,1,1)-dt.date(y-1,1,1)).days)]; con=np.mean([p(d,h) for d in days for h in range(24)]); T=C.defaultdict(float); S={}
for l in csv.reader(open(f'{R}/results/part/dump_{a}_{N}_{y}.csv'),delimiter=';'):
    pay,m,d,v,pl=l; k=(pay,m); v=float(v); s=S.get(k,(N-1)/2*12.5); T[k]+=24*v*float(np.mean(K[d]))
    for h,j in enumerate(map(int,pl.split())):
        q=j*12.5; pr=p(d,h); T[k]+=-pr*q/e if q>0 else -pr*q*e; s+=q; x,u=X.get((d,h),(0,None)); g=min(v,x); u=pr if u is None else u
        if g>0: T[k]+=g*(u if pay=='рынок' else con); s-=g/e
        if s<0: T[k]-=max(u if g>0 else pr,pr)*(-s*e); s=0
        s=min(s,(N-1)*12.5)
    S[k]=s
last=[(dt.date(y,12,31)-dt.timedelta(i)).isoformat() for i in range(28)]; w=np.mean([p(d,h) for d in last for h in range(24)])
import glob
J={(r['pay'],r['method']):float(r['total']) for f in glob.glob(f'{R}/results/part/hist_{a}_{N}_*.csv') for r in csv.DictReader(open(f)) if int(r['year'])==y}
for k in T: T[k]+=(S[k]-(N-1)/2*12.5)*e*w; print(a,N,y,*k,'python',round(T[k]),'julia',round(J[k]),'разность %.5f %%'%(100*(T[k]/J[k]-1)))
