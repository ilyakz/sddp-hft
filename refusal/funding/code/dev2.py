import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from model import *
p=load(['train']); X,f=features(p); a=day('2021-01-01'); r=[]
for src,h in (('прогноз 3',3),('прогноз 7',7)):
    g=ridge_walk(p,X,h,day('2020-07-01'))
    for lam in (4,6,8,10,14): x,o,t,l=simulate(p,Multi(p,g,lam*1e-4),a,p.n); r.append((round(float(x.sum()),4),src,lam,round(float(o.mean()),2),t,[round(float(100*x[day(f'{y}-01-01')-a:day(f'{y}-12-31')+1-a].sum()),2) for y in (2021,2022,2023)])); print(r[-1],flush=True)
m=Multi(p,g,6e-4); m.fit(p.n-1); print('сетка прогноза, б.п.',(m.c*1e4).round(1)); print('преимущество позиции, б.п.',(m.adv*1e4).round(0),'вход при >',SIDE*1e4,'выход при <',-SIDE*1e4)
