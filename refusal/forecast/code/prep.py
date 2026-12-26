# Готовит суточные таблицы для расчёта: python3 -I code/prep.py train|test
# data/{part}_{район}_{price,fc,fcnw,cl}.csv и call: по часам — энергия вызова при резерве 12,5..50 МВт и её оплата по рынку; k — плата за готовность
import sys,os,warnings; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); warnings.filterwarnings('ignore')
from fc import *
part=sys.argv[1]; tr=part=='train'
P,n=prices([('spot_a',1),('spot_b',1)]+([] if tr else [('spot_c',1)])); F=wfeat(weather({'train'} if tr else {'train','test'},n),n)
f=day('2024-10-01'); l=day('2025-12-31') if tr else day('2026-12-20'); np.savetxt(f'{ROOT}/data/{part}_days.csv',[f,l,n],fmt='%d'); LV=[12.5,25,37.5,50]
def dump(name,A): np.savetxt(f'{ROOT}/data/{part}_{name}.csv',A,fmt='%.3f',delimiter=',')
for a in ('DK1','DK2'):
    dump(f'{a}_price',np.nan_to_num(P[a],nan=-9999)); E=run(P,F,n,a,f,l,30.); G=run(P,F,n,a,f,l,30.,use_weather=False); N=naive(P,n,a)['среднее28']
    for nm,X in (('fc',E),('fcnw',G),('cl',N)): dump(f'{a}_{nm}',np.nan_to_num(X.reshape(n,-1),nan=-9999))
    C1=np.zeros((n,24,9)); cnt=np.zeros((n,24))
    for q in (['eam_train'] if tr else ['eam_train','eam_test']):
        for r in csv.DictReader(open(f'{RAW}/{q}.csv')):
            if r['PriceArea']!=a: continue
            d=day(r['TimeDK'][:10]); h=int(r['TimeDK'][11:13])
            if not 0<=d<n: continue
            x=float(r['TotalmFRRUpMW'] or 0); p=float(r['mFRRSAUpEUR'] or r['mFRRDAUpEUR'] or 'nan')
            if x>0 and p!=p: p=np.nan_to_num(P[a][d,h])
            cnt[d,h]+=1
            for i,v in enumerate(LV): e=min(v,x)/4; C1[d,h,i]+=e; C1[d,h,4+i]+=e*(p if x>0 else 0)
            C1[d,h,8]+=min(x,50)/4
    kap=np.zeros(n); kc=np.zeros(n)
    for q in (['cm_train'] if tr else ['cm_train','cm_test']):
        for r in csv.DictReader(open(f'{RAW}/{q}.csv')):
            d=day(r['TimeDK'][:10])
            if r['PriceArea']==a and 0<=d<n: kap[d]+=float(r['UpPriceEUR'] or 0); kc[d]+=1
    kap/=np.maximum(kc,1); ok=(cnt.sum(1)>=90)*1.; dump(f'{a}_call',np.column_stack([ok,kap,C1.reshape(n,-1)])); g=slice(day('2025-03-05'),l+1)
    print(a,part,'суток без данных о вызове',int((ok[g]==0).sum()),'без платы за готовность',int((kc[g]==0).sum()),'средняя плата',kap[g].mean().round(1) if tr else '')
