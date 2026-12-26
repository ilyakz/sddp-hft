# Общая таблица: дни x монеты. Состав на дату — только по обороту прошлых 30 суток. Используется всеми расчётами.
import csv,glob,os,re,json,datetime as dt,numpy as np
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); D0=dt.date(2019,9,1); day=lambda s:(dt.date.fromisoformat(s)-D0).days; date=lambda d:(D0+dt.timedelta(int(d))).isoformat()
STABLE={'USDCUSDT','BUSDUSDT','TUSDUSDT','USDPUSDT','DAIUSDT','FDUSDUSDT','USTUSDT','USTCUSDT','EURUSDT','GBPUSDT','PAXGUSDT','XAUTUSDT','USD1USDT','RLUSDUSDT','USDEUSDT','XUSDUSDT','BFUSDUSDT','AEURUSDT'}
def mult(s): m=re.match(r'^(10+)[A-Z]',s); return int(m.group(1)) if m else 1
def prices(parts):
    names=sorted({os.path.basename(f)[5:-4] for p in parts for f in glob.glob(f'{R}/data/{p}/perp_*.csv') if os.path.getsize(f)>60}); names=[s for s in names if s not in STABLE]
    n=day({'train':'2023-12-31','test':'2026-12-25'}[parts[-1]])+1; A={k:np.full((n,len(names)),np.nan) for k in ('pc','ph','pq','sc','sq','so')}
    for j,s in enumerate(names):
        for p in parts:
            for kind,cols in (('perp',(('pc','close'),('ph','high'),('pq','quote'))),('spot',(('sc','close'),('sq','quote'),('so','open')))):
                f=f'{R}/data/{p}/{kind}_{s}.csv'
                if os.path.exists(f):
                    for r in csv.DictReader(open(f)):
                        d=day(r['date'])
                        if 0<=d<n:
                            for a,c in cols: A[a][d,j]=float(r[c])
        fq=glob.glob(f'{R}/data/*/spot_{s}.csv'); k=mult(s)
        med=np.nanmedian(A['pc'][:,j]/A['sc'][:,j]) if np.isfinite(A['sc'][:,j]).any() else np.nan
        if k>1 and med>k/3: A['sc'][:,j]*=k; A['so'][:,j]*=k          # спот без множителя
    return names,A
def universe(A,top=20,look=30,minhist=30):
    # состав на месяц: top по меньшему из оборотов спота и фьючерса за прошлые 30 суток, известных к началу месяца
    n,m=A['pc'].shape; U=np.zeros((n,m),bool); q=np.fmin(A['pq'],A['sq']); q[np.isnan(A['pq'])|np.isnan(A['sq'])]=np.nan; cur=np.zeros(m,bool)
    for d in range(n):
        if d>=look and (d==look or date(d)[8:]=='01'):
            w=q[d-look:d]; v=np.where(np.isfinite(w).sum(0)>=minhist,np.nansum(w,0),0); o=np.argsort(-v)[:top]; cur=np.zeros(m,bool); cur[o[v[o]>0]]=True
        U[d]=cur
    return U
if __name__=='__main__':
    import sys; parts=['train'] if sys.argv[1]=='train' else ['train','test']; N,A=prices(parts); U=universe(A); first=day('2020-01-01') if sys.argv[1]=='train' else day('2024-01-01')
    need=[N[j] for j in np.where(U[first:].any(0))[0]]; open(f'{R}/data/{sys.argv[1]}/need.txt','w').write('\n'.join(need)); print('монет всего',len(N),'когда-либо в составе',len(need)); print(' '.join(need))
    b=np.log(A['pc']/A['sc']); bad=[(N[j],int((np.abs(b[:,j])>.1).sum()),date(np.where(np.abs(b[:,j])>.1)[0][0])) for j in range(len(N)) if (np.abs(b[:,j])>.1).any()]; print('базис больше 10%:',bad)
    end=[(N[j],date(np.where(np.isfinite(A['pc'][:,j]))[0][-1])) for j in range(len(N)) if np.isnan(A['pc'][-1,j])]; print('фьючерс снят с торгов до конца:',end)
