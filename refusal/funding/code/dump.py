# Записывает решения многошаговой модели и средние результаты для check.py. python3 -I code/dump.py train|test
import sys,os,json; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from model import *
part=sys.argv[1]; p=load(['train'] if part=='train' else ['train','test']); X,f=features(p); a=day('2021-01-01') if part=='train' else day('2024-01-01'); b=p.n if part=='train' else day('2026-12-20')+1; g=ridge_walk(p,X,7,day('2020-07-01')); M=Multi(p,g,6e-4); D={}
def ch(t,h): s=M(t,h); D[date(t)]=[p.N[j] for j in s]; return s
x=simulate(p,ch,a,b)[0]; y=simulate(p,threshold(p,f[7],8e-4,0),a,b)[0]; json.dump(D,open(f'{R}/results/decisions_{part}.json','w')); json.dump({'многошаговая':float(x.mean()*36500),'простое правило':float(y.mean()*36500)},open(f'{R}/results/means_{part}.json','w'),ensure_ascii=False)
