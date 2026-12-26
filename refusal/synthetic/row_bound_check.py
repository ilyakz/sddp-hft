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
