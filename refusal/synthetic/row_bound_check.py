# Проверка: f(v)-h(v) <= sum p q+ x(1-x/X) <= X/4 sum p q+ ; потеря решения строки не больше этой оценки; при x из {0,X} строка точна; при нескольких заявках оценки складываются
import numpy as np
rng=np.random.default_rng(4); bad=0; tight=0; ex=0; N=20000
for _ in range(N):
    S=rng.integers(1,9); p=rng.dirichlet(np.ones(S)); X=rng.uniform(1,20); two=rng.random()<.3
    x=rng.choice([0,X],S) if two else rng.uniform(0,X,S); q=rng.normal(0,1,S); v=np.unique(np.r_[0,x,X,np.linspace(0,X,200)])[:,None]
    f=(p*q*np.minimum(v,x)).sum(1); h=(p*(np.minimum(q,0)*np.minimum(v,x)+np.maximum(q,0)*v*x/X)).sum(1); g=(p*np.minimum(q,0)*np.minimum(v,x)).sum(1)
    B=(p*np.maximum(q,0)*x*(1-x/X)).sum(); gap=f-h; bad+=(gap<-1e-9).any() or (gap>B+1e-9).any() or B>X/4*(p*np.maximum(q,0)).sum()+1e-9
    vh=np.argmin(h); bad+= f[vh]-f.min()>B+1e-9; tight=max(tight,((f[vh]-f.min())/B) if B>1e-9 else 0)
    if two: ex+=1; bad+=abs(f[vh]-f.min())>1e-9
print('нарушений',bad,'из',N,'; наибольшая доля оценки',round(tight,3),'; случаев «всё или ничего»',ex)

# Пример из статьи: заявка исполнена целиком, а секущая ошибается
from fractions import Fraction as F
p,x,q,X=[F(1,3)]*3,[5,5,10],[F(-3,5),F(1),F(0)],10
f=lambda v:sum(a*b*min(v,c) for a,b,c in zip(p,q,x)); h=lambda v,X=X:sum(a*(b*min(v,c) if b<0 else b*F(v*min(c,X),X)) for a,b,c in zip(p,q,x))
v=min(range(11),key=lambda v:(h(v),v)); w=min(range(6),key=lambda v:(h(v,5),v))
print('пример: объём',v,', обещание',h(v),', на деле',f(v),', лучшее',min(map(f,range(11))),'; с X по выгодным сценариям объём',w)
# Вариант: X - наибольший спрос среди выгодных сценариев, спрос обрезан по X
rng=np.random.default_rng(11); bad=n=less=0
for _ in range(20000):
    S=rng.integers(2,8); p=rng.dirichlet(np.ones(S)); x=rng.uniform(0,10,S); q=rng.normal(0,1,S)
    if (q<0).sum()==0 or x[q<0].max()<=0: continue
    n+=1; X0=x.max(); X1=x[q<0].max(); y=np.minimum(x,X1); g=np.unique(np.r_[0,x]); g1=g[g<=X1+1e-12][:,None]
    f=lambda v:(p*q*np.minimum(v,x)).sum(-1); h=(p*(np.minimum(q,0)*np.minimum(g1,y)+np.maximum(q,0)*g1*y/X1)).sum(1); vh=g1[np.argmin(h)]
    B0=(p*np.maximum(q,0)*x*(1-x/X0)).sum(); B1=(p*np.maximum(q,0)*y*(1-y/X1)).sum(); L=f(vh)-f(g[:,None]).min(); bad+=(L>B1+1e-9)+(B1>B0+1e-9); less+=B1<B0-1e-9
print('вариант: нарушений',bad,'из',n,'; оценка стала меньше в',less)
