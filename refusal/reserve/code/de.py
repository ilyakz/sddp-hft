# Право отказа в настоящих недельных договорах на вторичный резерв (SRL), Германия.
# Поставщик выбирает, сколько МВт поставить на каждом месте очереди по цене энергии. Цена энергии r закреплена на неделю, вызывают от дешёвых к дорогим.
# Исполнение: min(v, max(0, X - Q)), X — вызванный объём, Q — принятые заявки с ценой ниже r. Замещение энергии — по обычной цене того же часа.
# python3 -I code/de.py dev|test [K=13] [V=100] [lp=1]
import csv,json,os,sys,glob,datetime as dt,numpy as np
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); PROD=('POS_HT','POS_NT','NEG_HT','NEG_NT'); f=lambda s: float(s.replace('.','').replace(',','.')) if ',' in s else float(s or 0)
def easter(y):
    a=y%19;b=y//100;c=y%100;d=b//4;e=b%4;g=(8*b+13)//25;h=(19*a+b-d-g+15)%30;i=c//4;k=c%4;l=(32+2*e+2*i-h-k)%7;m=(a+11*h+22*l)//451; q=h+l-7*m+114; return dt.date(y,q//31,q%31+1)
HOL=set()
for y in range(2014,2019): E=easter(y); HOL|={dt.date(y,1,1),dt.date(y,5,1),dt.date(y,10,3),dt.date(y,12,25),dt.date(y,12,26),E-dt.timedelta(2),E+dt.timedelta(1),E+dt.timedelta(39),E+dt.timedelta(50)}
def last_sun(y,m): d=dt.date(y,m,31); return d-dt.timedelta((d.weekday()+1)%7)
def local(u):       # UTC -> Берлин
    a=dt.datetime.combine(last_sun(u.year,3),dt.time(1)); b=dt.datetime.combine(last_sun(u.year,10),dt.time(1)); return u+dt.timedelta(hours=2 if a<=u<b else 1)
def bids(w):
    D={p:[] for p in PROD}
    for r in csv.DictReader(open(f'{R}/data/bids/{w}.csv',encoding='latin1'),delimiter=';'):
        p=r['PRODUKTNAME']; v=f(r['BEZUSCHLAGTE_LEISTUNG [MW]']) if 'BEZUSCHLAGTE_LEISTUNG [MW]' in r else f(r['ANGEBOTENE_LEISTUNG [MW]'])*(r['ZUSCHLAG'].strip()=='ja')
        if p in D and v>0: D[p].append((f(r['ARBEITSPREIS [EUR/MWh]'])*(1 if r['AP_ZAHLUNGSRICHTUNG'].startswith('Netz') else -1),v,f(r['LEISTUNGSPREIS [EUR/MW]'])))
    return {p:np.array(sorted(x)) for p,x in D.items()}
def load(first,last):
    sp={}
    for r in json.load(open(f'{R}/data/eds/de.json'))['records']:
        if r['SpotPriceEUR'] is not None: sp[r['HourUTC'][:13]]=r['SpotPriceEUR']
    W={}
    for w in sorted(os.path.basename(x)[:-4] for x in glob.glob(f'{R}/data/bids/*.csv')):
        if first<=w<=last: W[w]={p:[[],[]] for p in PROD}
    for y in range(int(first[:4]),int(last[:4])+1):
        for r in csv.DictReader(open(f'{R}/data/act/afrr_{y}.csv',encoding='utf-8-sig'),delimiter=';'):
            u=dt.datetime.strptime(r['Datum']+r['von'],'%d.%m.%Y%H:%M'); l=local(u); d=l.date(); w=(d-dt.timedelta(d.weekday())).isoformat()
            if w not in W: continue
            s=sp.get(u.strftime('%Y-%m-%dT%H'))
            if s is None or not r['Deutschland (Positiv)'] or r['Deutschland (Positiv)']=='N.A.': continue
            z='HT' if d.weekday()<5 and 8<=l.hour<20 and d not in HOL else 'NT'
            for g,c in (('POS','Deutschland (Positiv)'),('NEG','Deutschland (Negativ)')): W[w][f'{g}_{z}'][0].append(f(r[c])); W[w][f'{g}_{z}'][1].append(s)
    # недели, где вызовы не опубликованы (меньше 660 четвертей часа из 672), исключаются и из проверки, и из сценариев; их заявки остаются для мест очереди
    return {w:{p:dict(X=np.array(v[0]),s=np.array(v[1]),b=b[p],full=len(x['POS_HT'][0])+len(x['POS_NT'][0])>=660) for p,v in x.items()} for w,x in W.items() for b in [bids(w)]}
MODES=('точное','отказ','строка','слой','оболочка')
def payoff(p,o,r,V,step):
    # прибыль недели на заявку с ценой r: строки — объёмы 0, step..V; столбцы — точное, отказ, строка, слой; без платы за готовность
    b=o['b']; Q=b[b[:,0]<r,1].sum(); x=np.clip(o['X']-Q,0,V); m=(r-o['s']) if p[0]=='P' else (r+o['s']); v=np.arange(0,V+1,step)[:,None]; F=np.minimum(v,x); S=v*x/V
    return np.stack([(m*F).sum(1),(np.maximum(m,0)*F).sum(1),(np.maximum(m,0)*F+np.minimum(m,0)*S).sum(1),(m*S).sum(1)],1)/4
def envelope(y):    # вогнутая оболочка значений на равномерной сетке
    y=y.copy(); n=len(y); h=[0]
    for i in range(1,n):
        while len(h)>1 and (y[i]-y[h[-2]])*(h[-1]-h[-2])>=(y[h[-1]]-y[h[-2]])*(i-h[-2]): h.pop()
        h.append(i)
    return np.interp(np.arange(n),h,y[h])
def knap(G):        # G[место, объём]: распределить общий предел; среди равных — меньший объём и более раннее место
    J,N=G.shape; B=np.full(N,0.0); arg=np.zeros((J,N),int)
    for j in range(J):
        C=np.full((N,N),-np.inf)
        for k in range(N): C[k:,k]=B[:N-k]+G[j,k]
        arg[j]=C.argmax(1); B=C.max(1)
    n=int(np.argmax(np.round(B,6))); val=B[n]; v=np.zeros(J,int)
    for j in range(J-1,-1,-1): v[j]=arg[j,n]; n-=v[j]
    return v,val
def run(first,last,start,K=13,V=100,step=10,lp=1.0,places=range(0,2000,100)):
    D=load(first,last); ws=sorted(D); out=[]
    for w in ws:
        if w<start: continue
        hist=[(dt.date.fromisoformat(w)-dt.timedelta(7*i)).isoformat() for i in range(2,2+K)]; hist=[h for h in hist if h in D and D[h]['POS_HT']['full']]; prev=(dt.date.fromisoformat(w)-dt.timedelta(7)).isoformat()
        if len(hist)<0.7*K or prev not in D or not D[w]['POS_HT']['full']: continue
        for p in PROD:
            pb=D[prev][p]['b']; cum=np.cumsum(pb[:,1]); lev=np.unique([pb[min(np.searchsorted(cum,q,side='right'),len(pb)-1),0]-0.01 for q in places if q<cum[-1]]); k=lp*np.quantile(pb[:,2],.25)
            H=np.array([[payoff(p,D[h][p],r,V,step) for r in lev] for h in hist]).mean(0); vol=np.arange(0,V+1,step); H=H+k*vol[None,:,None]
            A=np.array([payoff(p,D[w][p],r,V,step)[:,0] for r in lev]); ok=k<=D[w][p]['b'][:,2].max()
            E=np.array([envelope(H[j,:,0]) for j in range(len(lev))]); f0=H[:,:,0]
            for m,G in zip(MODES,(f0,H[:,:,1],H[:,:,2],H[:,:,3],E)):
                v,val=knap(G); act=sum(A[j,v[j]] for j in range(len(lev)))+k*vol[v].sum(); exp=sum(f0[j,v[j]] for j in range(len(lev)))
                out.append((w,p,m,val,exp,act if ok else 0.0,vol[v].sum(),(vol[v]*lev).sum()/max(1,vol[v].sum()),k,int(ok)))
    return out
if __name__=='__main__':
    part=sys.argv[1]; K=int(sys.argv[2]) if len(sys.argv)>2 else 13; V=int(sys.argv[3]) if len(sys.argv)>3 else 100; lp=float(sys.argv[4]) if len(sys.argv)>4 else 1.0
    a={'dev':('2014-05-05','2014-12-22','2014-08-04'),'test':('2014-09-01','2018-07-02','2015-01-05')}[part]; o=run(*a,K=K,V=V,step=V//10,lp=lp)
    with open(f'{R}/results/{part}_K{K}_V{V}_lp{lp:g}.csv','w') as h:
        h.write('week,product,model,promise,expected,actual,volume,price,k,ok\n'); [h.write(','.join(str(round(z,4)) if isinstance(z,float) else str(z) for z in x)+'\n') for x in o]
    import collections; T=collections.defaultdict(list)
    for x in o: T[(x[1],x[2])].append(x)
    for p in PROD: print(p,len(T[(p,'точное')]),' | '.join(f"{m}: обещ {np.mean([x[3] for x in T[(p,m)]]):.0f} факт {np.mean([x[5] for x in T[(p,m)]]):.0f} объём {np.mean([x[6] for x in T[(p,m)]]):.0f} цена {np.mean([x[7] for x in T[(p,m)]]):.0f}" for m in MODES))
