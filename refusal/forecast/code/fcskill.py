# Точность прогноза на проверочном годе (описательно): python3 -I code/fcskill.py
import numpy as np,os
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); f=lambda x: np.loadtxt(f'{R}/data/test_{x}.csv',delimiter=',')
import datetime as dt; D0=dt.date(2023,11,1); a0=(dt.date(2026,1,1)-D0).days; a1=(dt.date(2026,12,20)-D0).days
for a in ('DK1','DK2'):
    P=f(a+'_price'); n=len(P); o=[]
    for nm in ('fc','fcnw','cl'):
        E=f(f'{a}_{nm}').reshape(n,6,24); o.append([np.sqrt(np.mean([(E[d,k]-P[d+k])**2 for d in range(a0,a1+1)])) for k in range(6)])
    y=[np.sqrt(np.mean([(P[d-1]-P[d+k])**2 for d in range(a0,a1+1)])) for k in range(6)]; o=np.array(o)
    print(a,'средняя цена',P[a0:a1+1].mean().round(1)); [print('  ',s,v.round(1)) for s,v in (('прогноз',o[0]),('без погоды',o[1]),('среднее 28 сут',o[2]),('вчера',np.array(y)))]; print('   убрано дисперсии ошибки против среднего за 28 сут, %',(100*(1-(o[0]/o[2])**2)).round(0))
