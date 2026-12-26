# Таблица потерь: python3 -I code/table.py train|test
import csv,sys,glob,os,collections as C
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); part=sys.argv[1]; D={}
for f in sorted(glob.glob(f'{R}/results/sweep_{part}_SE?.csv')):
    for r in csv.DictReader(open(f)): D[(r['area'],int(r['days']),r['pay'],float(r['ks']),r['method'])]=(float(r['total']),float(r['offer']),float(r['promise']))
print(part,'потеря отказа / одной строки / одного слоя к точному расчёту, %, и средний резерв точное→отказ')
for pay in ('рынок','0.5','1.0','1.5'):
    for ks in (0.0,.25,1.0):
        print(f'-- оплата {pay}, готовность ×{ks}')
        for a in ('SE1','SE2','SE3','SE4'):
            o=[]
            for d in (1,3,10,30,120):
                k=(a,d,pay,ks)
                if (*k,'слой') not in D: o.append('—'); continue
                e=D[(*k,'точное')]; l=lambda m:100*(1-D[(*k,m)][0]/e[0]); o.append(f"{l('отказ'):5.2f}/{l('строка'):5.2f}/{l('слой'):5.2f} ({e[1]:4.1f}→{D[(*k,'отказ')][1]:4.1f})")
            print('  ',a,' | '.join(o))
