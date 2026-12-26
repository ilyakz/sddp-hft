# f(v)=sum p q min(v,x): если q не убывает по x, у f один спуск и один подъём (квазивыпукла); без этого бывает иначе
import random
from fractions import Fraction as Fr
random.seed(20261226)
def quasi(p,q,x):
    vs=sorted(set([0]+x)); f=[sum(a*b*min(v,c) for a,b,c in zip(p,q,x)) for v in vs]
    up=False
    for a,b in zip(f,f[1:]):
        if b>a: up=True
        elif b<a and up: return False
    return True
N=20000; bad_m=bad_r=conv_m=0
def convex(p,q,x):
    vs=sorted(set([0]+x)); f=[sum(a*b*min(v,c) for a,b,c in zip(p,q,x)) for v in vs]
    s=[Fr(b-a)/(w-u) for a,b,u,w in zip(f,f[1:],vs,vs[1:])]
    return all(a<=b for a,b in zip(s,s[1:]))
bad_sum=0; prev=None
for _ in range(N):
    n=random.randint(2,8); w=[random.randint(1,9) for _ in range(n)]; p=[Fr(a,sum(w)) for a in w]
    x=sorted(random.randint(1,30) for _ in range(n)); q=[random.randint(-10,10) for _ in range(n)]
    bad_r+=not quasi(p,q,x)
    qs=sorted(q)
    # при равных x важна только средняя q; сортировка даёт неубывание
    bad_m+=not quasi(p,qs,x); conv_m+=convex(p,qs,x)
    if prev: # сумма двух таких функций от одного v
        P,Q,X=prev; bad_sum+=not quasi(p+P,qs+Q,x+X)
    prev=(p,qs,x)
print("монотонная q: не квазивыпукла",bad_m,"из",N,"; выпукла",conv_m)
print("любая q: не квазивыпукла",bad_r,"из",N)
print("сумма двух монотонных: не квазивыпукла",bad_sum,"из",N-1)
