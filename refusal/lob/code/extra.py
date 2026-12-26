# Описательно: спокойные и бурные дни, годы, связь с ходом цены, условия с доплатой. python3 -I extra.py папка_eval папка_desc
import sys,glob; sys.argv=[sys.argv[0],*sys.argv[1:]]
sys.path.insert(0,'.')
from stats import *
import numpy as np
desc={}
for f in glob.glob(sys.argv[2]+'/*.txt'):
    a=open(f).read().strip().split('\n')[0].split(';')
    if len(a)>16: desc[(a[0]+'_'+a[1],a[2])]=(float(a[15]),float(a[16]),float(a[11]))      # спред, разброс хода за 10 с, объём млн
vol=np.array([[desc.get((i,d),(np.nan,)*3)[1] for d in DATES] for i in INST]); spr=np.array([[desc.get((i,d),(np.nan,)*3)[0] for d in DATES] for i in INST])
for r in 'АБ':
    ref,row=mat(MAIN,r,'отказ'),mat(MAIN,r,'строка'); har=row-ref; opt=mat(MAIN,r,'отказ',5); rep=mat(MAIN,r,'строка',6)-mat(MAIN,r,'отказ',6); ok=~np.isnan(har); fil=mat(MAIN,r,'отказ',3); prom=mat(MAIN,r,'отказ',4)
    print(f'== правило {r}: пар {ok.sum()}, вред больше нуля в {np.mean(har[ok]>0):.3f}, наименьший {har[ok].min():.3f}, наибольший {har[ok].max():.1f}; вред <= цены опциона в {np.mean(har[ok]<=opt[ok]):.3f}; обещание/результат {prom[ok].mean():.2f}/{ref[ok].mean():.2f}; б.п. на исполненную единицу: {ref[ok].sum()/fil[ok].sum():.2f}')
    print('   ранговая корреляция вреда: с ценой опциона',round(sp(har[ok],opt[ok]),3),', с проигрышем на сценариях',round(sp(har[ok],rep[ok]),3),', с разбросом цены',round(sp(har[ok],vol[ok]),3),'; после деления на разброс: цена опциона',round(sp((har/vol)[ok],(opt/vol)[ok]),3),', проигрыш',round(sp((har/vol)[ok],(rep/vol)[ok]),3))
    for t,nm in enumerate(('спокойные','средние','бурные')):
        m=np.zeros_like(ok)
        for i in range(len(INST)): v=vol[i]; q=np.nanquantile(v,[t/3,(t+1)/3]); m[i]=(v>=q[0])&((v<q[1])|(t==2))&ok[i]
        print('  ',nm,f'разброс {vol[m].mean():.1f} б.п.: отказ {ref[m].mean():.2f}, строка {row[m].mean():.3f}, цена опциона {opt[m].mean():.2f}, вред/предсказано {har[m].sum()/rep[m].sum():.2f}')
    for y in ('2021','2022','2023','2024'):
        m=np.array([[d[:4]==y for d in DATES] for _ in INST])&ok; print('  ',y,f'пар {m.sum()}: обещано {prom[m].mean():.2f}, отказ {ref[m].mean():.2f}, строка {row[m].mean():.3f}, вред/предсказано {har[m].sum()/rep[m].sum():.2f}')
    # условия вместе: признак отделяет опасные от безопасных, в том числе при доплате
    A=[];Bp=[];C1=[]
    for cl in ('середина','рынок'):
        for fee in ('0.0','2.0','-0.5','-2.5'):
            cfg=('осн','60','{r}',cl,fee,'1080','1.0'); h=mat(cfg,r,'строка')-mat(cfg,r,'отказ'); p=mat(cfg,r,'строка',6)-mat(cfg,r,'отказ',6); o=mat(cfg,r,'отказ',5); A.append(h[ok]);Bp.append(p[ok]);C1.append(o[ok])
    A,Bp,C1=map(np.concatenate,(A,Bp,C1)); print(f'   все 8 сочетаний комиссии и закрытия вместе, пар {len(A)}: ранговая корреляция с проигрышем {sp(A,Bp):.3f}, с ценой опциона {sp(A,C1):.3f}; предсказан проигрыш < 0,1: пар {np.sum(Bp<.1)}, вред в них {A[Bp<.1].mean():.3f} (наибольший {A[Bp<.1].max() if np.any(Bp<.1) else 0:.2f}); предсказан > 1: пар {np.sum(Bp>1)}, вред > 0 в {np.mean(A[Bp>1]>0):.3f}')
