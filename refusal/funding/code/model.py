# Прогноз ставки, простые правила и многошаговая модель. Решение на сутки t принимается в 00:00 UTC по сведениям до этого момента;
# ставка, начисленная ровно в 00:00 суток t, уже известна и новой позиции не достаётся.
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from panel import *
K=5; LEV=2.0; NOT=1/(1+1/LEV)          # пять мест по 1/5 капитала; на месте 2/3 капитала — спот и столько же продано фьючерса, 1/3 — залог
SIDE=.0010+.0005+.0003                 # одна сторона: рыночная комиссия спота и фьючерса и 3 б.п. на спред обеих ног
class P: pass
def load(parts,rf_file=f'{R}/data/dtb3.csv'):
    p=P(); p.N,A=prices(parts); p.U=universe(A); n,m=p.U.shape; p.n,p.m=n,m; p.__dict__.update(A); p.F=np.full((n+1,m),np.nan)       # F[t]: сумма ставок за (t 00:00, t+1 00:00]
    for j,s in enumerate(p.N):
        for q in parts:
            f=f'{R}/data/{q}/fund_{s}.csv'
            if not os.path.exists(f): continue
            for r in csv.DictReader(open(f)):
                x=(int(r['time'])-60000)/86400000-(D0-dt.date(1970,1,1)).days; d=int(np.floor(x))      # начисление в 00:00 относится к прошедшим суткам
                if 0<=d<n: p.F[d,j]=(0 if np.isnan(p.F[d,j]) else p.F[d,j])+float(r['rate'])
    p.F=p.F[:n]; p.rf=np.full(n,np.nan)
    for r in csv.DictReader(open(rf_file)):
        d=day(r['observation_date'])
        if 0<=d<n and r['DTB3'] not in ('','.'): p.rf[d]=float(r['DTB3'])/100/360
    for d in range(1,n):
        if np.isnan(p.rf[d]): p.rf[d]=p.rf[d-1]
    p.rf=np.nan_to_num(np.concatenate([[0],p.rf[:-1]]))          # известная накануне
    b=np.log(p.pc/p.sc); p.basis=b
    # прибыль за сутки t на единицу начальной стоимости: спот вырос, фьючерс продан, ставка получена
    S0=np.vstack([np.full(m,np.nan),p.sc[:-1]]); P0=np.vstack([np.full(m,np.nan),p.pc[:-1]]); p.P0=P0
    p.pnl=(p.sc-S0)/P0-(p.pc-P0)/P0+p.F*(1+(p.pc/P0-1)/2); p.dead=np.isnan(p.pc)&np.isfinite(P0)
    return p
def rmean(X,w):
    Y=np.full_like(X,np.nan); c=np.nancumsum(X,0); k=np.cumsum(np.isfinite(X),0); z=np.zeros((1,X.shape[1])); c=np.vstack([z,c]); k=np.vstack([z,k])
    for t in range(1,len(X)): a=max(0,t-w); kk=k[t]-k[a]; Y[t]=np.where(kk>=max(1,.6*w),(c[t]-c[a])/np.maximum(kk,1),np.nan)       # среднее за w суток до t, без t
    return Y
FE=['f1','f3','f7','f14','f30','basis','basis7','mkt1','mkt7','ret7','ret30','один']
def features(p,clip=60e-4):
    F=np.clip(p.F,-clip,clip); f={w:rmean(F,w) for w in (1,3,7,14,30)}; lag=lambda X:np.vstack([np.full(X.shape[1],np.nan),X[:-1]]); B=np.clip(lag(p.basis),-.02,.02); Uu=np.where(p.U,1,np.nan); mk=lambda X:np.repeat(np.nanmean(X*Uu,1)[:,None],p.m,1); lp=np.log(p.pc); r=lambda w: np.clip(lag(lp-np.vstack([np.full((w,p.m),np.nan),lp[:-w]])),-1,1)
    return np.stack([f[1],f[3],f[7],f[14],f[30],B,np.clip(rmean(p.basis,7),-.02,.02),mk(f[1]),mk(f[7]),r(7),r(30),np.ones_like(B)],2),f
def target(p,h,X=None,clip=60e-4):      # среднее за сутки t..t+h-1
    Y=np.clip(p.F if X is None else X,-clip,clip); T=np.full_like(Y,np.nan); T[:len(Y)-h+1]=np.mean([Y[i:len(Y)-h+1+i] for i in range(h)],0); return T
def ridge_walk(p,X,h,first,lam=30.,Y=None):  # веса пересчитываются первого числа по уже закрытым целям; учатся на всех монетах состава
    T=target(p,h) if Y is None else Y; out=np.full((p.n,p.m),np.nan); ok=p.U&np.isfinite(X).all(2); w=None
    for t in range(first,p.n):
        if w is None or date(t)[8:]=='01':
            I=ok[:t-h+1]&np.isfinite(T[:t-h+1])
            if I.sum()<300: continue
            A=X[:t-h+1][I]; y=T[:t-h+1][I]; mu=A.mean(0); sd=A.std(0)+1e-12; mu[-1]=0; sd[-1]=1; Z=(A-mu)/sd; D=lam*np.eye(Z.shape[1]); D[-1,-1]=0; w=np.linalg.solve(Z.T@Z+D,Z.T@y); s=(mu,sd)
        out[t]=((X[t]-s[0])/s[1])@w
    out[~np.isfinite(X).all(2)]=np.nan; return out
def simulate(p,choose,a,b,side=SIDE,slots=K,liq=.45,reset=.25,detail=False):
    # choose(t, held) -> множество монет. Возвращает суточную прибыль на капитал сверх ставки без риска, занятость, обороты
    pos={}; out=np.zeros(b-a); occ=np.zeros(b-a); trades=0; liqs=[]; parts=np.zeros((b-a,3)); hold=[]
    for t in range(a,b):
        S=set(choose(t,set(pos))); u=NOT/slots; g=0.; cost=0.
        for j in list(pos):
            if j not in S: e=pos.pop(j); cost+=u*side*p.P0[t,j]/e[0]; trades+=1; hold.append(t-e[2])
        for j in S:
            if j not in pos: pos[j]=[p.P0[t,j],p.P0[t,j],t]; cost+=u*side; trades+=1
        for j in list(pos):
            e=pos[j]; q=p.P0[t,j]/e[0]; x=p.pnl[t,j]
            if np.isnan(x):        # фьючерс или спот перестал торговаться: выход по последней цене с тройными издержками
                cost+=3*side*u*q; pos.pop(j); liqs.append((date(t),p.N[j],'снят')); continue
            if p.ph[t,j]>e[1]*(1+liq): cost+=u*q*.05+2*side*u*q; liqs.append((date(t),p.N[j],'ликвидация')); e[1]=p.pc[t,j]      # залог кончился: штраф 5% и продажа фьючерса заново
            g+=u*q*x; parts[t-a,0]+=u*q*p.F[t,j]; parts[t-a,1]+=u*q*(x-p.F[t,j]); r=p.pc[t,j]/e[1]
            if abs(r-1)>reset: cost+=u*side*abs(p.pc[t,j]/e[0]-1); e[0]=e[1]=p.pc[t,j]                                             # возврат к исходной стоимости места
        out[t-a]=g-cost-len(pos)/slots*p.rf[t]; parts[t-a,2]=-cost; occ[t-a]=len(pos)/slots
    return (out,occ,trades,liqs,parts,hold) if detail else (out,occ,trades,liqs)
def threshold(p,sig,enter,leave,slots=K):
    def ch(t,held):
        s=sig[t]; keep=[j for j in held if p.U[t,j] and np.isfinite(s[j]) and s[j]>=leave]; keep=sorted(keep,key=lambda j:-s[j])[:slots]; c=[j for j in np.where(p.U[t]&np.isfinite(s)&np.isfinite(p.P0[t]))[0] if s[j]>=enter and j not in held]
        return keep+sorted(c,key=lambda j:-s[j])[:slots-len(keep)]
    return ch
def always(p,names):
    J=[p.N.index(x) for x in names]
    return lambda t,held: [j for j in J if np.isfinite(p.P0[t,j])]
class Multi:
    # Состояние монеты — прогноз x. Функция ценности «в позиции» и «вне позиции» решается на сетке по цепи Маркова, оценённой на прошлом;
    # lam — плата за занятое место (что оно принесло бы с другой монетой), сверх ставки без риска.
    def __init__(s,p,sig,lam,side=SIDE,bins=24,gamma=.995,out=1/400.,min_obs=1500): s.p,s.sig,s.lam,s.side,s.b,s.g,s.o,s.mo=p,sig,lam,side,bins,gamma,out,min_obs; s.adv=None
    def fit(s,t):
        p=s.p; x=s.sig[:t]; I=p.U[:t-1]&np.isfinite(x[:-1])&np.isfinite(x[1:])&np.isfinite(p.pnl[:t-1]); 
        if I.sum()<s.mo: return
        a=x[:-1][I]; b=x[1:][I]; y=np.clip(p.F[:t-1][I],-.006,.006); e=np.quantile(a,np.linspace(0,1,s.b+1)[1:-1]); i=np.searchsorted(e,a); j=np.searchsorted(e,b); n=s.b
        M=np.zeros((n,n)); np.add.at(M,(i,j),1); M=(M+np.eye(n)*.5+.02); M/=M.sum(1,keepdims=True); s.c=np.array([a[i==k].mean() for k in range(n)]); w=np.polyfit(a,y,1); r=np.polyval(w,s.c)
        rent=(s.lam+p.rf[t]/NOT); Vi=np.zeros(n); Vo=np.zeros(n); cs=s.side
        for _ in range(4000):
            A=np.maximum(Vi,Vo-cs); B=np.maximum(Vo,Vi-cs); ni=r-rent+s.g*((1-s.o)*(M@A)+s.o*((M@Vo)-cs)); no=s.g*(M@B)
            d=max(np.abs(ni-Vi).max(),np.abs(no-Vo).max()); Vi,Vo=ni,no
            if d<1e-9: break
        s.adv=Vi-Vo; s.M=M; s.r=r
    def __call__(s,t,held):
        if s.adv is None or date(t)[8:]=='01': s.fit(t)
        if s.adv is None: return []
        p=s.p; x=s.sig[t]; C=np.where(np.isfinite(x)&np.isfinite(p.P0[t])&p.U[t])[0]; a=np.interp(x[C],s.c,s.adv); k=np.where(np.isin(C,list(held)),a+s.side,a-s.side); o=np.argsort(-k)[:K]; return [int(C[i]) for i in o if k[i]>0]
def boot(x,B=14,n=10000,seed=1):
    r=np.random.default_rng(seed); ix=[np.arange(i,min(i+B,len(x))) for i in range(0,len(x),B)]; s=np.array([x[i].sum() for i in ix]); l=np.array([len(i) for i in ix]); p=r.integers(0,len(ix),(n,len(ix))); return s[p].sum(1)/l[p].sum(1)
def line(nm,x,occ=None,tr=None):
    b=boot(x)*36500; c=np.cumsum(x); dd=(np.maximum.accumulate(np.r_[0,c])-np.r_[0,c]).max()*100; m=[x[i:i+30].sum()*100 for i in range(0,len(x)-29,30)]
    return f"{nm:34s} {x.mean()*36500:6.2f} [{np.percentile(b,2.5):6.2f};{np.percentile(b,97.5):6.2f}] % в год сверх кассы; просадка {dd:5.2f} %; худшие 30 суток {min(m):6.2f} %"+(f"; занято {occ.mean():.2f}" if occ is not None else '')+(f"; сделок {tr}" if tr is not None else '')
