# Проверки после рецензии, Дания 2009–2022. Описательно. python3 -I code/stats2.py
import csv,glob,math,numpy as np,collections as C,os
exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'stats.py'),encoding='utf-8').read().split('# --- Германия')[0])
H={}
for f in glob.glob(f'{R}/results/part/hist_*.csv'):
    for r in csv.DictReader(open(f)): H[(r['area'],int(r['N']),int(r['year']),'база '+r['pay'],r['method'])]=(float(r['total']),float(r['called']),float(r['short']),float(r.get('option_price') or 0),float(r['mean_price']))
for f in glob.glob(f'{R}/results/part2/*.csv'):
    for l in open(f): a,n,v,y,m,t,o,c,s=l.strip().split(','); H[(a,int(n),int(y),v,m)]=(float(t),float(c),float(s))
Y=range(2009,2023); A=('DK1','DK2'); NN=(81,321); T=lambda *k: H[k][0]
def ci(x): m=x.mean(); q=tq(len(x)-1)*x.std(ddof=1)/math.sqrt(len(x)); return f'{m:5.2f} [{m-q:.2f}; {m+q:.2f}], лет с потерей {int((x>0).sum())} из {len(x)}'
L=lambda v,a,n,y: 100*(1-T(a,n,y,v,'отказ')/T(a,n,y,v,'строка'))
print('Потеря права отказа против строки, % прибыли строки')
for v in ('база твёрдая','день','наценка','пятая','покупка','база рынок','штраф375','штраф750'):
    if not all((a,n,y,v,'строка') in H for a in A for n in NN for y in Y): print(v,'ещё считается'); continue
    g=lambda AA,N2: ci(np.array([np.mean([L(v,a,n,y) for a in AA for n in N2]) for y in Y])); print(f'{v:13s} все {g(A,NN)}'); print('              10 ч',g(A,(81,)),'| 40 ч',g(A,(321,))); print('              DK1',g(('DK1',),NN),'| DK2',g(('DK2',),NN))
    print('              случаев (район, запас, год) с потерей',sum(L(v,a,n,y)>0 for a in A for n in NN for y in Y),'из 56; непоставка, % вызванного: отказ',round(100*sum(H[(a,n,y,v,'отказ')][2] for a in A for n in NN for y in Y)/sum(H[(a,n,y,v,'отказ')][1] for a in A for n in NN for y in Y),1),'строка',round(100*sum(H[(a,n,y,v,'строка')][2] for a in A for n in NN for y in Y)/sum(H[(a,n,y,v,'строка')][1] for a in A for n in NN for y in Y),1))
RU=('половина0','половина4','цена0','цена4')
if all((a,n,y,'правила',m) in H for a in A for n in NN for y in range(2008,2023) for m in RU):
    best=lambda a,n,y: max(RU,key=lambda m:T(a,n,y-1,'правила',m)); W=lambda a,n,y: 100*(T(a,n,y,'база рынок','точное')/T(a,n,y,'правила',best(a,n,y))-1); g=lambda AA,N2: ci(np.array([np.mean([W(a,n,y) for a in AA for n in N2]) for y in Y]))
    print('Многошаговая модель против лучшего из четырёх правил прошлого года: все',g(A,NN)); print('   10 ч',g(A,(81,)),'| 40 ч',g(A,(321,)))
    top=lambda a,n,y: 100*(T(a,n,y,'база рынок','точное')/max(T(a,n,y,'правила',m) for m in RU)-1); print('   против лучшего правила того же года (подсказка из будущего):',ci(np.array([np.mean([top(a,n,y) for a in A for n in NN]) for y in Y])),'| 40 ч',ci(np.array([np.mean([top(a,321,y) for a in A]) for y in Y])))
o=np.array([[np.mean([H[(a,n,y,'база твёрдая','отказ')][3] for n in NN]) for a in A] for y in Y]); h=np.array([[np.mean([T(a,n,y,'база твёрдая','строка')-T(a,n,y,'база твёрдая','отказ') for n in NN]) for a in A] for y in Y]); rk=lambda v: np.argsort(np.argsort(v)).astype(float); s=lambda u,v: np.corrcoef(rk(u.ravel()),rk(v.ravel()))[0,1]
print('Цена опциона и вред: тот же год',round(s(o,h),2),'DK1',round(s(o[:,0],h[:,0]),2),'DK2',round(s(o[:,1],h[:,1]),2),'; вред следующего года',round(s(o[:-1],h[1:]),2))
