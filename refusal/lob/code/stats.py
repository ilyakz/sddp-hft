# Подсчёт по ПЛАН.md: python3 -I stats.py папка [файл исключённых]. Прибыль — б.п. от предела заявки на одно окно, все десять заявок вместе.
import csv,glob,sys,math,collections as C,numpy as np
D=C.defaultdict(lambda:np.zeros(7)); F=('windows','profit','posted','filled','promise','option','replay')
for f in sorted(glob.glob(sys.argv[1]+'/*.csv')):
    for r in csv.DictReader(open(f)): D[(r['kind'],r['H'],r['rule'],r['close'],r['fee'],r['N'],r['vmul'],r['model'],r['inst'],r['day'])]+=np.array([float(r[k]) for k in F])
INST=sorted({k[8] for k in D}); DATES=sorted({k[9] for k in D}); MAIN=('осн','60','{r}','середина','0.0','1080','1.0')
def get(cfg,rule,model,z,inst,day):          # среднее на окно; знаменатель — число окон
    k=tuple(x.replace('{r}',rule) for x in cfg); w=D.get((*k,'всегда',inst,day)); 
    if w is None or w[0]==0: return np.nan
    v=D.get((*k,model,inst,day)); return 0.0 if v is None else v[z]/w[0]
def mat(cfg,rule,model,z=1): return np.array([[get(cfg,rule,model,z,i,d) for d in DATES] for i in INST])
def betacf(a,b,x):
    c=1.0; d=1-(a+b)*x/(a+1); d=1/(d if abs(d)>1e-300 else 1e-300); h=d
    for m in range(1,300):
        for num in (m*(b-m)*x/((a+2*m-1)*(a+2*m)),-(a+m)*(a+b+m)*x/((a+2*m)*(a+2*m+1))):
            d=1+num*d; d=1/(d if abs(d)>1e-300 else 1e-300); c=1+num/c; c=c if abs(c)>1e-300 else 1e-300; h*=d*c
        if abs(d*c-1)<1e-14: break
    return h
def ibeta(a,b,x):
    if x<=0: return 0.0
    if x>=1: return 1.0
    l=math.exp(math.lgamma(a+b)-math.lgamma(a)-math.lgamma(b)+a*math.log(x)+b*math.log1p(-x)); return l*betacf(a,b,x)/a if x<(a+1)/(a+b+2) else 1-l*betacf(b,a,1-x)/b
def tp(t,n): return ibeta(n/2,.5,n/(n+t*t))
def tq(n,p=.05):
    a,b=0.0,100.0
    for _ in range(100): m=(a+b)/2; a,b=(m,b) if tp(m,n)>p else (a,m)
    return a
def tt(x):          # среднее, интервал, p для «больше нуля» (двусторонний критерий, неверный знак -> 1)
    x=x[~np.isnan(x)]; n=len(x); m=x.mean(); s=x.std(ddof=1)/n**.5; t=m/s if s>0 else 0; q=tq(n-1); return m,m-q*s,m+q*s,(tp(t,n-1) if m>0 else 1.0),n
rk=lambda x: np.argsort(np.argsort(x,kind='stable'),kind='stable').astype(float)
sp=lambda a,b: np.corrcoef(rk(a),rk(b))[0,1]
if __name__=='__main__':
    print('дат',len(DATES),'инструментов',len(INST),'дней',sum((k[0],k[1],k[2],k[3],k[4],k[7])==('осн','60','А','середина','0.0','всегда') for k in D))
    P=[]; rng=np.random.default_rng(1); pick=rng.integers(0,len(DATES),(10000,len(DATES)))
    H={}
    for r in 'АБ':
        ref,row=mat(MAIN,r,'отказ'),mat(MAIN,r,'строка'); H[r]=(ref,row,row-ref)
    def add(name,ps,txt): P.append((name,max(ps))); print(name,'|',txt)
    x={r:tt(np.nanmean(H[r][2],0)) for r in 'АБ'}; add('1. Все вместе: вред права отказа',[x[r][3] for r in 'АБ'],'; '.join(f'{r}: {x[r][0]:.2f} [{x[r][1]:.2f}; {x[r][2]:.2f}] p={x[r][3]:.2g}' for r in 'АБ'))
    for i,s in enumerate(INST):
        x={r:tt(H[r][2][i]) for r in 'АБ'}; add(f'{i+2}. {s}: вред',[x[r][3] for r in 'АБ'],'; '.join(f'{r}: {x[r][0]:.2f} [{x[r][1]:.2f}; {x[r][2]:.2f}] p={x[r][3]:.2g} n={x[r][4]}, дней с вредом {np.nanmean(H[r][2][i][~np.isnan(H[r][2][i])]>0):.2f}' for r in 'АБ'))
    x={r:tt(np.nanmean(-0.1*H[r][0]+H[r][1],0)) for r in 'АБ'}; add('7. Одна строка теряет не больше 10 %',[x[r][3] for r in 'АБ'],'; '.join(f'{r}: доля {np.nanmean(np.nanmean(H[r][1],0))/np.nanmean(np.nanmean(H[r][0],0)):.4f}, запас {x[r][0]:.3f} [{x[r][1]:.3f}; {x[r][2]:.3f}] p={x[r][3]:.2g}' for r in 'АБ'))
    t8=[];p8=[];t9=[];p9=[]
    for r in 'АБ':
        opt=mat(MAIN,r,'отказ',5); rep=mat(MAIN,r,'строка',6)-mat(MAIN,r,'отказ',6); har=H[r][2]; ok=~np.isnan(har)
        def f(ix): m=ok[:,ix]; return sp(har[:,ix][m],opt[:,ix][m]),har[:,ix][m].sum()/rep[:,ix][m].sum()
        b=np.array([f(q) for q in pick[:4000]]); e=f(np.arange(len(DATES)))
        t8.append(f'{r}: {e[0]:.3f} [{np.percentile(b[:,0],2.5):.3f}; {np.percentile(b[:,0],97.5):.3f}]'); p8.append((1+np.sum(b[:,0]<=.5))/4001)
        t9.append(f'{r}: {e[1]:.3f} [{np.percentile(b[:,1],2.5):.3f}; {np.percentile(b[:,1],97.5):.3f}], ранговая корреляция {sp(har[ok],rep[ok]):.3f}, линейная {np.corrcoef(har[ok],rep[ok])[0,1]:.3f}'); p9.append(max((1+np.sum(b[:,1]<=.8))/4001,(1+np.sum(b[:,1]>=1.25))/4001))
    add('8. Цена опциона упорядочивает дни (ранговая корреляция > 0,5)',p8,'; '.join(t8)); add('9. Вред / предсказанный проигрыш от 0,8 до 1,25',p9,'; '.join(t9))
    o=sorted(range(len(P)),key=lambda i:P[i][1]); adj=[0]*len(P); m=0
    for q,i in enumerate(o): m=max(m,min(1,(len(P)-q)*P[i][1])); adj[i]=m
    print('-- поправка Холма на',len(P)); [print(f'{n}: p={p:.3g}, с поправкой {a:.3g} {"ПОДТВЕРЖДЕНА" if a<.05 else "не подтверждена"}') for (n,p),a in zip(P,adj)]
    def line(cfg,r):
        a=[np.nanmean(np.nanmean(mat(cfg,r,m,z),0)) for m,z in (('отказ',4),('отказ',1),('строка',1),('слой',1),('изломы',1),('всегда',1),('отказ',3),('строка',3),('отказ',5))]; rep=np.nanmean(np.nanmean(mat(cfg,r,'строка',6)-mat(cfg,r,'отказ',6),0)); h=tt(np.nanmean(mat(cfg,r,'строка')-mat(cfg,r,'отказ'),0)); w=tt(np.nanmean(mat(cfg,r,'строка'),0))
        return f'обещано {a[0]:6.2f} | отказ {a[1]:7.2f} | строка {a[2]:6.2f} [{w[1]:.2f}; {w[2]:.2f}] | один слой {a[3]:6.2f} | изломы {a[4]:6.2f} | всегда {a[5]:7.2f} | исполнено отказ {a[6]:.2f}, строка {a[7]:.3f} | вред {h[0]:.2f} [{h[1]:.2f}; {h[2]:.2f}] | предсказано: цена опциона {a[8]:.2f}, проигрыш {rep:.2f}'
    print('\n== Все условия, среднее по инструментам и датам')
    for k in sorted({q[:7] for q in D if q[2]=='А'},key=lambda k:(k[0]!='осн',k)):
        cfg=(k[0],k[1],'{r}',*k[3:])
        for r in 'АБ': print(k[0],'H',k[1],r,k[3],'комиссия',k[4],'N',k[5],'V̄×',k[6],'|',line(cfg,r))
    print('\n== По инструментам, главные условия')
    for i,s in enumerate(INST):
        for r in 'АБ': print(s,r,f'дней {np.sum(~np.isnan(H[r][0][i]))}: обещано {np.nanmean(mat(MAIN,r,"отказ",4)[i]):.2f}, отказ {np.nanmean(H[r][0][i]):.2f}, строка {np.nanmean(H[r][1][i]):.3f}, цена опциона {np.nanmean(mat(MAIN,r,"отказ",5)[i]):.2f}, проигрыш на сценариях {np.nanmean((mat(MAIN,r,"строка",6)-mat(MAIN,r,"отказ",6))[i]):.2f}; внутри инструмента: ранг.корр с ценой опциона {sp(H[r][2][i][~np.isnan(H[r][2][i])],mat(MAIN,r,"отказ",5)[i][~np.isnan(H[r][2][i])]):.2f}, с проигрышем {sp(H[r][2][i][~np.isnan(H[r][2][i])],(mat(MAIN,r,"строка",6)-mat(MAIN,r,"отказ",6))[i][~np.isnan(H[r][2][i])]):.2f}')
