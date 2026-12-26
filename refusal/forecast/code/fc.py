# Прогноз цены на завтра и ещё 5 дней. Решение для суток D принимается в 9:00 накануне (D-1) по датскому времени.
# Известно в этот момент: цены по D-1 включительно (опубликованы в полдень D-2) и прогнозы погоды, сделанные не позже конца D-2.
# Для суток D+k берётся прогноз погоды с заблаговременностью k+2 суток (previous_day{k+2}): расчёт начат не позже 23:00 D-2, за 10 часов до решения.
import csv,os,sys,glob,datetime as dt,numpy as np,collections as C
from zoneinfo import ZoneInfo
ROOT=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); RAW=ROOT+'/data/raw'; TZ=ZoneInfo('Europe/Copenhagen'); K=6
D0=dt.date(2023,11,1); day=lambda s: (dt.date.fromisoformat(s)-D0).days
def prices(parts):
    P=C.defaultdict(lambda:C.defaultdict(list))
    for f,c in parts:
        if not os.path.exists(f'{RAW}/{f}.csv'): continue
        for r in csv.DictReader(open(f'{RAW}/{f}.csv')):
            t=r.get('HourDK') or r['TimeDK']; v=r.get('SpotPriceEUR') or r.get('DayAheadPriceEUR')
            if v: P[r['PriceArea']][(day(t[:10]),int(t[11:13]))].append(float(v))
    n=max(k[0] for a in P for k in P[a])+1; out={}
    for a in P:
        M=np.full((n,24),np.nan)
        for (d,h),v in P[a].items():
            if d>=0: M[d,h]=np.mean(v)
        for d in range(n):                                  # пропавший час при переводе часов
            z=np.isnan(M[d]); 
            if 0<z.sum()<=2: M[d,z]=np.interp(np.flatnonzero(z),np.flatnonzero(~z),M[d,~z])
        out[a]=M
    return out,n
def weather(tags,n):
    W={}
    for f in glob.glob(f'{RAW}/w_*_*.csv'):
        b=os.path.basename(f)[2:-4]; tag=b.split('_')[0]
        if tag not in tags: continue
        p=b.split('_')[-1]; m='gfs' if 'gfs' in b else 'ec'
        for r in csv.DictReader(open(f)):
            t=dt.datetime.fromisoformat(r['utc']).replace(tzinfo=dt.timezone.utc).astimezone(TZ); d=(t.date()-D0).days
            if not 0<=d<n: continue
            for v,s in (('wind_speed_10m','w'),('shortwave_radiation','r'),('temperature_2m','t')):
                if (p,s,m) not in W: W[(p,s,m)]=np.full((K,n,24),np.nan)
                A=W[(p,s,m)]
                for k in range(K):
                    x=r[f'{v}_{k+2}']
                    if x!='': A[k,d,t.hour]=float(x)
    Z={}
    for p,s in {(p,s) for p,s,_ in W}:
        with np.errstate(all='ignore'): Z[(p,s)]=np.nanmean(np.stack([W[(p,s,m)] for m in ('gfs','ec') if (p,s,m) in W]),0)
    return Z
def smooth_nan(x):
    i=np.arange(len(x)); z=np.isnan(x); return x if not z.any() or z.all() else np.interp(i,i[~z],x[~z])
def wfeat(Z,n):
    c=lambda w: np.clip(w/3.6,0,14)**2/20           # км/ч -> м/с, грубая кривая мощности
    m=lambda ps,s,g=lambda x:x: np.nanmean(np.stack([g(Z[(p,s)]) for p in ps]),0)
    F=[m(('dk1w','nsea','katt','dk2'),'w',c),m(('den','dee'),'w',c),m(('ses','nos'),'w',c),m(('dk1w','dk2'),'r')/100,m(('dee','des'),'r')/100,m(('dk2','den','dee','des'),'t')/10,m(('nos','ses'),'t')/10]
    F=[np.stack([np.stack([smooth_nan(f[k,:,h]) for h in range(24)],1) for k in range(K)]) for f in F]
    return F
def features(P,F,n,a,k,h,use_weather=True):
    # строка d — сутки D; цель — цена суток D+k, час h; все цены не позже D-1
    M=P[a]; de=P['DE']; no=P['NO2']; se=P['SE4']; X=[]; lag=lambda A,j: np.concatenate([np.full(j,np.nan),A[:n-j]]) if j else A
    X+= [lag(M[:,h],1),lag(M[:,h],2),lag(M[:,h],7-k) if k<6 else lag(M[:,h],7)]
    mm=M.mean(1); cs=np.nancumsum(np.nan_to_num(mm)); roll=lambda L: np.array([np.nanmean(M[max(0,d-L):d,h]) if d>=3 else np.nan for d in range(n)])
    X+= [lag(mm,1),lag(M.max(1),1),lag(M.min(1),1),roll(7),roll(28),lag(de[:,h],1),lag(de.mean(1),1),lag(no.mean(1),1),lag(se[:,h],1)]
    tgt=[D0+dt.timedelta(days=int(d)+k) for d in range(n)]; wd=np.array([t.weekday() for t in tgt]); doy=np.array([t.timetuple().tm_yday for t in tgt])*2*np.pi/365.25
    hol=np.array([(t.month,t.day) in {(1,1),(12,24),(12,25),(12,26),(12,31),(5,1),(6,5)} for t in tgt])
    X+= [(wd==0)*1.,(wd==5)*1.,((wd==6)|hol)*1.,np.sin(doy),np.cos(doy)]
    if use_weather:
        for f in F:
            g=np.full((n,24),np.nan); g[:n-k]=f[k,k:]; X+=[g[:,h],g.mean(1)]
        dk=np.full((n,24),np.nan); dk[:n-k]=F[0][k,k:]; X+=[dk[:,h]*lag(mm,1)/50]
    y=np.full(n,np.nan); y[:n-k]=M[k:,h]; return np.stack(X,1),y
def ridge(X,y,lam):
    mu=X.mean(0); sd=X.std(0)+1e-9; Z=(X-mu)/sd; b=np.linalg.solve(Z.T@Z+lam*np.eye(Z.shape[1]),Z.T@(y-y.mean())); return mu,sd,b,y.mean()
def run(P,F,n,a,first,last,lam=30.,clip=(-60,400),use_weather=True):
    # прогноз для суток D = first..last, веса обновляются первого числа по всем уже известным целям
    out=np.full((n,K,24),np.nan); cl=lambda M: np.clip(M,*clip); Q={z:cl(P[z]) for z in P}
    months=sorted({((D0+dt.timedelta(days=d)).year,(D0+dt.timedelta(days=d)).month) for d in range(first,last+1)})
    for k in range(K):
        for h in range(24):
            X,y=features(Q,F,n,a,k,h,use_weather); ok=~np.isnan(X).any(1)
            for Y,m in months:
                s=max(first,(dt.date(Y,m,1)-D0).days); e=min(last,(dt.date(Y+(m==12),m%12+1,1)-D0).days-1); d=np.arange(n); tr=ok&~np.isnan(y)&(d+k<s)
                mu,sd,b,c=ridge(X[tr],y[tr],lam); q=np.arange(s,e+1); q=q[ok[q]]; out[q,k,h]=c+((X[q]-mu)/sd)@b
    return out
def naive(P,n,a):
    M=P[a]; y1=np.full((n,K,24),np.nan); wk=np.full((n,K,24),np.nan); cl=np.full((n,K,24),np.nan); wd=np.array([(D0+dt.timedelta(days=d)).weekday()>=5 for d in range(n+K)])
    for d in range(28,n):
        for k in range(K):
            y1[d,k]=M[d-1]; wk[d,k]=M[d+k-7]; past=np.arange(d-28,d); s=past[wd[past]==wd[d+k]]; cl[d,k]=np.nanmean(M[s],0)
    return dict(вчера=y1,неделя=wk,среднее28=cl)
def target(P,n,a):
    T=np.full((n,K,24),np.nan)
    for k in range(K): T[:n-k,k]=P[a][k:]
    return T
if __name__=='__main__':
    P,n=prices([('spot_a',1),('spot_b',1)]); F=wfeat(weather({'train'},n),n); f=day('2024-10-01'); l=day('2025-12-31')
    for a in ('DK1','DK2'):
        T=target(P,n,a); N=naive(P,n,a); g=slice(f,l+1); rm=lambda E: np.sqrt(np.nanmean(E[g]**2,axis=(0,2)))
        for lam in (10.,100.,1000.):
            E=run(P,F,n,a,f,l,lam)-T; print(a,'λ',lam,'RMSE по дням вперёд',rm(E).round(1),'смещение',np.nanmean(E[g],axis=(0,2)).round(1))
        E0=run(P,F,n,a,f,l,100.,use_weather=False)-T; print(a,'без погоды',rm(E0).round(1))
        for z in N: print(a,z,rm(N[z]-T).round(1))
