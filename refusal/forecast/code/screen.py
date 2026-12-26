# Отбор области: какую долю ошибки лучшего наивного прогноза убирает простой прогноз. Только данные до 31.12.2025. python3 -I code/screen.py
import sys,os,json,csv,warnings; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); warnings.filterwarnings('ignore')
from fc import *
def walk(X,y,ok_from,step,lam=30.,gap=1):
    p=np.full(len(y),np.nan); ok=~np.isnan(X).any(1)
    for s in range(ok_from,len(y),step):
        tr=ok&~np.isnan(y)&(np.arange(len(y))<s-gap); q=np.arange(s,min(s+step,len(y))); q=q[ok[q]]
        if len(q): mu,sd,b,c=ridge(X[tr],y[tr],lam); p[q]=c+((X[q]-mu)/sd)@b
    return p
def rep(name,y,p,naive):
    m=~np.isnan(p)&~np.isnan(y); [m.__iand__(~np.isnan(v)) for v in naive.values()]; r=lambda q: np.sqrt(np.mean((y[m]-q[m])**2)); nb=min(naive,key=lambda z:r(naive[z])); a,b=r(p),r(naive[nb])
    print(f'{name:58s} n={m.sum():6d}  ошибка {a:8.2f}, лучший наивный «{nb}» {b:8.2f}; убрано {100*(1-a/b):5.1f} % ошибки, {100*(1-(a/b)**2):5.1f} % дисперсии ошибки')
lag=lambda x,j: np.concatenate([np.full(j,np.nan),x[:-j]])
P,n=prices([('spot_a',1),('spot_b',1)]); F=wfeat(weather({'train'},n),n); f=day('2024-10-01'); l=day('2025-12-31')
for a in ('DK1','DK2'):
    T=target(P,n,a); N=naive(P,n,a); E=run(P,F,n,a,f,l,30.); np.save(f'{ROOT}/data/fc_train_{a}.npy',E)
    for k in (0,1,3,5): rep(f'цена электричества {a}, через {k+1} сут',T[f:l+1,k].ravel(),E[f:l+1,k].ravel(),{z:N[z][f:l+1,k].ravel() for z in N})
# вызов резерва: часы вызова вверх за сутки
X=C.defaultdict(lambda:np.zeros(n)); 
for r in csv.DictReader(open(RAW+'/eam_train.csv')):
    d=day(r['TimeDK'][:10])
    if d<n: X[r['PriceArea']][d]+=min(50,float(r['TotalmFRRUpMW'] or 0))/4
b0=day('2025-03-05')
for a in ('DK1','DK2'):
    y=X[a].copy(); y[:b0]=np.nan; E=np.load(f'{ROOT}/data/fc_train_{a}.npy')[:,0]; ma=np.array([np.nanmean(y[max(b0,d-29):d-1]) if d>b0+9 else np.nan for d in range(n)])
    G=[E.mean(1),E.max(1),E.max(1)-E.min(1)]+[g[0].mean(1) for g in F]+[lag(y,2),ma]; G=np.stack(G,1); p=walk(G,y,day('2025-07-01'),30,100.,2); rep(f'объём вызова резерва {a}, МВт·ч за сутки',y,p,{'среднее 28 сут':ma,'позавчера':lag(y,2)})
# спрос на электричество, данные доступны с опозданием не меньше недели
L=C.defaultdict(lambda:np.full((n,24),np.nan))
for r in csv.DictReader(open(RAW+'/load_train.csv')):
    d=day(r['HourDK'][:10])
    if 0<=d<n and r['GrossConsumptionMWh']: L[r['PriceArea']][d,int(r['HourDK'][11:13])]=float(r['GrossConsumptionMWh'])
for a in ('DK1','DK2'):
    y=np.stack([smooth_nan(L[a][:,h]) for h in range(24)],1); y[:day('2024-01-01')]=np.nan; pr=np.full((n,24),np.nan); wd=np.array([(D0+dt.timedelta(days=d)).weekday() for d in range(n)])
    for h in range(24):
        G=np.stack([lag(y[:,h],7),lag(y[:,h],14),lag(y.mean(1),7),(wd==5)*1.,(wd==6)*1.,(wd==0)*1.]+[g[0][:,h] for g in F],1); pr[:,h]=walk(G,y[:,h],f,30,10.,8)
    rep(f'спрос на электричество {a}, на завтра',y[f:].ravel(),pr[f:].ravel(),{'неделю назад':np.concatenate([np.full((7,24),np.nan),y[:-7]])[f:].ravel()})
# приток: расход реки через 5 суток
for s,nm in ((17,'Räktfors'),(2238,'Sorsele 2')):
    q=[]; 
    for ln in open(f'{ROOT}/../hydro_real/data/smhi/{s}.csv',encoding='utf-8-sig'):
        c=ln.split(';')
        if len(c)>2 and len(c[0])==10 and c[0][4]=='-' and c[1] and '2005-01-01'<=c[0]<='2025-02-28': q.append((c[0],float(c[1])))
    y=np.log(np.array([v for _,v in q])); doy=np.array([dt.date.fromisoformat(t).timetuple().tm_yday for t,_ in q]); m=len(y); h=5; Y=np.concatenate([y[h:],np.full(h,np.nan)])
    cl=np.array([np.mean(y[doy==d]) for d in range(1,367)]); G=np.stack([y,lag(y,1)-y,lag(y,3)-y,lag(y,7)-y,cl[(doy+h-1)%366],cl[(doy+h-1)%366]-cl[doy-1]],1); p=walk(G,Y,m//2,365,1.,6); rep(f'расход реки {nm}, через 5 сут (логарифм)',100*Y,100*p,{'как сегодня':100*y,'как сегодня + сезон':100*(y+cl[(doy+h-1)%366]-cl[doy-1])})
# перевозки: поездки в транспорте Чикаго, известны с опозданием не меньше недели
R=json.load(open(RAW+'/cta.json')); y=np.array([float(r['total_rides']) for r in R])/1e3; ds=[dt.date.fromisoformat(r['service_date'][:10]) for r in R]; wd=np.array([d.weekday() for d in ds]); hol=np.array([r['day_type']=='U' for r in R])*1.; dy=np.array([d.timetuple().tm_yday for d in ds])*2*np.pi/365.25
G=np.stack([lag(y,7),lag(y,14),lag(y,21),hol,lag(hol,7),(wd==5)*1.,(wd==6)*1.,np.sin(dy),np.cos(dy),np.sin(2*dy),np.cos(2*dy)],1); p=walk(G,y,730,30,3.,8); rep('поездки в транспорте Чикаго, на завтра, тыс.',y,p,{'неделю назад':lag(y,7)})
print('биржа (profit/ОТЧЁТ.md): корреляция прогноза с ходом цены за 10 с 0,165 и 0,070, то есть убрано 2,7 % и 0,5 % дисперсии')
