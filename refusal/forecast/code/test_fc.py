# Прогноз не видит будущего: порча всех цен с суток D и всех прогнозов погоды с заблаговременностью меньше k+2 суток не меняет прогноз для D
import sys,os,warnings; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); warnings.filterwarnings('ignore')
from fc import *
P,n=prices([('spot_a',1),('spot_b',1)]); W=weather({'train'},n); F=wfeat(W,n); rng=np.random.default_rng(1); bad=0; tot=0
for s in ('2025-03-17','2025-07-01','2025-11-30'):
    D=day(s); A=run(P,F,n,'DK1',D,D,30.)[D]; Q={a:P[a].copy() for a in P}
    for a in Q: Q[a][D:]=rng.uniform(-50,500,Q[a][D:].shape)
    G=[g.copy() for g in F]
    for g in G:
        for k in range(K): g[k,D+k+1:]=rng.uniform(0,9,g[k,D+k+1:].shape)       # погода для более поздних целей, чем D+k
    B2=run(Q,G,n,'DK1',D,D,30.)[D]; tot+=A.size; bad+=int((np.abs(A-B2)>1e-9).sum()); X2=run({a:P[a]+(np.arange(n)[:,None]==D-1)*50 for a in P},F,n,'DK1',D,D,30.)[D]; assert np.abs(X2-A).max()>.1      # а вчерашняя цена влияет
print('изменившихся значений',bad,'из',tot)
# время: последний час цели D+k, прогноз с заблаговременностью k+2 суток — сколько часов до решения в 9:00 накануне
for k in range(K):
    for s in ('2025-01-15','2025-07-15'):
        t=dt.datetime.fromisoformat(s).replace(tzinfo=TZ); tgt=(t+dt.timedelta(days=k,hours=23)).astimezone(dt.timezone.utc); start=tgt-dt.timedelta(days=k+2); dec=(t-dt.timedelta(hours=15)).astimezone(dt.timezone.utc); g=(dec-start).total_seconds()/3600; assert g>=10,(k,s,g)
print('запас между началом расчёта погоды и решением не меньше 10 часов')
