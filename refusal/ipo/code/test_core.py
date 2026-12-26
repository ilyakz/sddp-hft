# Ручные примеры. python3 -I code/test_core.py
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import core; from core import *
n=0
def eq(a,b,t=1e-6):
    global n; assert abs(a-b)<=t*max(1,abs(b)),(a,b); n+=1
L=dt.date(2020,1,6); Q=dt.date(2011,1,3)
z=lambda g,r,d=L,days=0: dict(open=d,g=g,r=r,days=days)
core.SELL=0.; 
eq(money(z(.2,0.5),13),13*15000*.2)              # недобор: дают всё
eq(money(z(.2,12.5),1),15000*.2*.1); eq(money(z(.2,12.5),13),15000*.2*.1)     # 12,5 лота спроса при 1,25 на человека: 10 заявителей на лот
eq(money(z(.2,10,Q),5),15000*5*.1*.2)            # пропорционально
eq(money(z(0,5,L,365),2),-2*15000*.06)           # деньги заморожены на год
S=[(.5,.1,12.5),(.5,-.2,.5)]                     # выгодное: 1 лот с p=0,1; убыточное: дают всё
eq(value('точное',S,1,0,True),15000*(.5*.1*.1-.5*.2)); eq(value('точное',S,10,0,True),15000*(.5*.1*.1-.5*.2*10))
eq(value('отказ',S,10,0,True),15000*.5*.1*.1); eq(value('строка',S,10,0,True),15000*(.5*.1*.1-.5*.2*10)); eq(value('слой',S,13,0,True),15000*(.5*.1*.1-.5*.2*13))
S2=[(1.,-.1,12.5)]; eq(value('строка',S2,13,0,True),-15000*.1*.1); eq(value('строка',S2,1,0,True),-15000*.1*.1/13)   # жребий, убыток: одна строка требует долю 1/13
assert decide('точное',S,0,True)[0]==0 and decide('отказ',S,0,True)[0]==1; n+=2
assert bday(dt.date(2024,5,3),1)==dt.date(2024,5,6); n+=1
D=data(last=dt.date(2016,12,31)); o=walk(D,dt.date(2015,1,1),modes=('точное',)); D2=[dict(x) for x in D]     # порча будущего не меняет решений
cut=dt.date(2016,3,1)
for x in D2:
    if x['list']>=cut: x['g']=9.; x['r']=.01
o2=walk(D2,dt.date(2015,1,1),modes=('точное',)); a=[r[('точное',k)][0] for r in o for k in('прогноз','без') if r['z']['close']<=cut]; b=[r[('точное',k)][0] for r in o2 for k in('прогноз','без') if r['z']['close']<=cut]; assert a==b and len(a)>30; n+=1
print('проверок пройдено',n,'; решений без изменения после порчи будущего',len(a))
