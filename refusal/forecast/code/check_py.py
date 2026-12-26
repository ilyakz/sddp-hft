# Второй способ: прибыль каждого метода пересчитывается по сырым файлам и записанным решениям, без store.jl и prep.py. python3 -I code/check_py.py train|test
import csv,sys,os,math,collections as C,numpy as np
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); part=sys.argv[1]; ETA=math.sqrt(.85); csv.field_size_limit(10**7)
P=C.defaultdict(list); Q=C.defaultdict(list); K=C.defaultdict(list)
for f,t,v in (('spot_a','HourDK','SpotPriceEUR'),('spot_b','TimeDK','DayAheadPriceEUR'),('spot_c','TimeDK','DayAheadPriceEUR')):
    if part=='train' and f=='spot_c': continue
    for r in csv.DictReader(open(f'{R}/data/raw/{f}.csv')):
        if r['PriceArea'][:2]=='DK' and r[v]: P[(r['PriceArea'],r[t][:10],int(r[t][11:13]))].append(float(r[v]))
P={k:sum(v)/len(v) for k,v in P.items()}
for r in csv.DictReader(open(f'{R}/data/raw/eam_{part}.csv')): Q[(r['PriceArea'],r['TimeDK'][:10],int(r['TimeDK'][11:13]))].append((float(r['TotalmFRRUpMW'] or 0),r['mFRRSAUpEUR'] or r['mFRRDAUpEUR']))
for r in csv.DictReader(open(f'{R}/data/raw/cm_{part}.csv')): K[(r['PriceArea'],r['TimeDK'][:10])].append(float(r['UpPriceEUR'] or 0))
def price(a,d,h): return P[(a,d,h)] if (a,d,h) in P else (P[(a,d,h-1)]+P[(a,d,h+1)])/2      # час, пропавший при переводе часов
tot=0; bad=0; worst=0; S=C.defaultdict(float)
for a in ('DK1','DK2'):
    y25=[v for (z,d,h),v in P.items() if z==a and ('2025-01-01'<=d<='2025-12-31' if part=='test' else '2024-12-01'<=d<='2025-04-30')]
    for N in (81,321):
        rows=list(csv.DictReader(open(f'{R}/results/daily_{part}_{a}_{N}.csv'))); fix=None
        for i,r in enumerate(rows):
            d=r['date']; pay=r['pay']; v=float(r['v']); soc=float(r['R0'])*12.5; cash=24*v*sum(K[(a,d)])/len(K[(a,d)]); plan=[int(z) for z in r['plan'].split()]
            if pay.startswith('твёрд') and fix is None:
                m=C.defaultdict(list); [m[(dd,h)].append(p) for (z,dd,h),p in P.items() if z==a]; days=sorted({dd for (z,dd,h) in P if z==a and ('2025-01-01'<=dd<='2025-12-31' if part=='test' else '2024-12-01'<=dd<='2025-04-30')}); fix=np.mean([price(a,dd,h) for dd in days for h in range(24)])
            for h in range(24):
                p=price(a,d,h); q=plan[h]*12.5; cash+= -p*q/ETA if q>0 else -p*q*ETA; soc+=q; e=m=0
                if v>0:
                    for x,u in Q[(a,d,h)]:
                        g=min(v,x)/4; e+=g; m+=g*(float(u) if u else p)
                    if e>0: cash+= m if pay.startswith('рынок') or pay=='без резерва' else fix*e; soc-=e/ETA
                if soc<0:
                    s=-soc*ETA; u=max(m/e if e>0 else p,p); u=max(u,500) if pay.endswith('500') else u; cash-=u*s; soc=0
                soc=min(soc,(N-1)*12.5)
            last=i+1==len(rows) or rows[i+1]['method']!=r['method'] or rows[i+1]['pay']!=pay
            if last:
                z=sorted({dd for (w,dd,h) in P if w==a and dd<=d})[-28:]; cash+=(soc-(N-1)/2*12.5)*ETA*np.mean([price(a,dd,h) for dd in z for h in range(24)])
            elif abs(float(rows[i+1]['R0'])*12.5-soc)>1: bad+=1
            tot+=1; e=abs(cash-float(r['profit'])); worst=max(worst,e); bad+=e>1.5; S[(pay,r['method'])]+=cash; S[(pay,r['method'],N)]+=cash
print(part,'суток сверено',tot,'расхождений больше 1,5 евро',bad,'наибольшее',round(worst,3))
g=lambda a,b,*n: 100*(S[(*a,*n)]/S[(*b,*n)]-1)
print('П1 %.3f  П2 %.3f  П3 %.3f  П4 %.3f  П5 %.3f %%'%(g(('рынок','полная'),('рынок','полная, среднее28')),g(('рынок','полная'),('рынок','правило')),g(('рынок','полная'),('рынок','один сценарий')),g(('твёрдая','строка'),('твёрдая','отказ'),81),g(('твёрдая','строка'),('твёрдая','полная'),81)))
