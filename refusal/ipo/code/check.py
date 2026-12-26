# Второй способ, без core.py: доход по исходной таблице и записанным решениям, жребий разыгрывается 4000 раз. python3 -I code/check.py
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import csv,datetime as dt,random,statistics as st
from load import india,num,date,R
T={}
for r in india()[1]:
    d=date(r['A']); o,l,x=num(r['H']),num(r['I']),num(r['F'])
    if o and l and x: T.setdefault(d.isoformat(),[]).append((r['B'],l/o-1,x))
rows=list(csv.DictReader(open(f'{R}/results/test.csv'))); random.seed(4); use={}
def days(d):
    n=3 if d>=dt.date(2023,12,1) else 6; c=d
    while n: c-=dt.timedelta(1); n-=c.weekday()<5
    return (d-c).days
S={'точное|прогноз':0.,'всегда|1':0.,'строка|без':0.,'отказ|без':0.}; sg=[]; a=b=0.
for r in rows:
    k=use.get(r['list'],0); use[r['list']]=k+1; n,g,x=sorted(T[r['list']],key=lambda z:z[0])[k]; p=1. if x<=1 else min(1,1.25/x); sg.append(g); a+=p*g; b+=p; f=.06*days(date(r['list']))/365
    for m in S:
        v=int(r['v:'+m])
        if v==0: continue
        if x<=1: q=v
        elif x/1.25>=1: q=sum(random.random()<p for _ in range(4000))/4000
        else: q=1+(1.25/x-1)/.25*(v-1)
        S[m]+=15000*(q*(g-.0015)-v*f)
print('размещений',len(rows),'простое среднее',round(100*st.mean(sg),2),'взвешенное',round(100*a/b,2),{m:round(v/len(rows)) for m,v in S.items()})
