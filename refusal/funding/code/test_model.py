# Проверки с ответом, посчитанным вручную, и контроль на подглядывание. python3 -I code/test_model.py
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import model as M; from model import *
ok=0; tot=0
def chk(n,a,b,tol=1e-12):
    global ok,tot; tot+=1; g=abs(a-b)<=tol; ok+=g; print('верно' if g else 'ОШИБКА',n,a,b)
def toy(pc,sc,F,ph=None,rf=0.):
    p=P(); p.pc,p.sc,p.F=[np.array(x,float)[:,None] for x in (pc,sc,F)]; p.n,p.m=p.pc.shape; p.ph=p.pc.copy() if ph is None else np.array(ph,float)[:,None]; p.N=['X']; p.U=np.ones((p.n,1),bool); p.rf=np.full(p.n,rf); S0=np.vstack([[np.nan],p.sc[:-1]]); p.P0=np.vstack([[np.nan],p.pc[:-1]])
    p.pnl=(p.sc-S0)/p.P0-(p.pc-p.P0)/p.P0+p.F*(1+(p.pc/p.P0-1)/2); return p
hold=lambda t,h:[0]
# 1. цены стоят, ставка 0,001 в сутки, 3 суток, без издержек: место 1, вложено 2/3
p=toy([100]*4,[100]*4,[0,.001,.001,.001]); chk('ставка без движения цены',simulate(p,hold,1,4,side=0,slots=1)[0].sum(),2/3*.003)
# 2. обе цены выросли на 10%: курс не важен, ставка берётся со средней цены суток
p=toy([100,110],[100,110],[0,.001]); chk('рост обеих цен',simulate(p,hold,1,2,side=0,slots=1)[0].sum(),2/3*.001*1.05)
# 3. базис: фьючерс был дороже на 1, сошёлся к споту
p=toy([101,100],[100,100],[0,0]); chk('сходящийся базис',simulate(p,hold,1,2,side=0,slots=1)[0].sum(),2/3*(1/101))
# 4. издержки: вход в сутки 1 и выход в сутки 2
p=toy([100]*4,[100]*4,[0,0,0,0]); chk('вход и выход',simulate(p,lambda t,h:[0] if t==1 else [],1,4,side=.002,slots=1)[0].sum(),-2/3*.004)
# 5. ставка без риска вычитается за занятый капитал
p=toy([100]*3,[100]*3,[0,0,0],rf=.0001); chk('плата за капитал',simulate(p,hold,1,3,side=0,slots=1)[0].sum(),-.0002)
# 6. ликвидация: цена в течение суток выросла на 50% и вернулась
p=toy([100,100],[100,100],[0,0],ph=[100,150]); chk('ликвидация',simulate(p,hold,1,2,side=.002,slots=1)[0].sum(),-2/3*(.002+.05+.004))
# 7. предел мест: из трёх монет берутся две лучшие
q=P(); q.n,q.m=3,3; q.U=np.ones((3,3),bool); q.P0=np.ones((3,3)); s=np.array([[0,0,0],[.3,.1,.2],[.3,.1,.2]]); chk('две лучшие',float(sorted(threshold(q,s,.05,0,slots=2)(1,set()))==[0,2]),1)
# 8. порог выхода ниже порога входа: удержание
s2=np.array([[0.]*3,[.3,0,0],[.04,0,0]]); chk('удержание до порога выхода',float(threshold(q,s2,.05,.03,slots=1)(2,{0})==[0]),1); chk('без позиции не входит',float(threshold(q,s2,.05,.03,slots=1)(2,set())==[]),1)
# 9. ценность: при ставке ниже платы за место и издержек позиция не открывается; при высокой — открывается
print('ручные примеры',ok,'из',tot)
if len(sys.argv)>1:      # порча будущего: всё после суток t заменяется шумом, решение суток t не должно измениться
    parts=['train'] if sys.argv[1]=='train' else ['train','test']; p=load(parts); X,f=features(p); a=day('2020-07-01') if sys.argv[1]=='train' else day('2024-01-01'); rng=np.random.default_rng(0); bad=0; n=0
    for t in rng.integers(a,p.n-20,12):
        z=load(parts)
        for A in (z.pc,z.ph,z.sc,z.pq,z.sq): A[t:]*=np.exp(rng.normal(0,.3,A[t:].shape))
        z.F[t:]=rng.normal(0,.003,z.F[t:].shape); z.basis=np.log(z.pc/z.sc); S0=np.vstack([np.full(z.m,np.nan),z.sc[:-1]]); z.P0=np.vstack([np.full(z.m,np.nan),z.pc[:-1]]); z.pnl=(z.sc-S0)/z.P0-(z.pc-z.P0)/z.P0+z.F*(1+(z.pc/z.P0-1)/2)
        Xz,fz=features(z); m0=(t-int(date(t)[8:])+1); w=[ridge_walk(q,Y,7,m0) for q,Y in ((p,X),(z,Xz))]; n+=2; bad+=not np.allclose(w[0][t],w[1][t],equal_nan=True)
        c=[Multi(q,g,.0) for q,g in ((p,f[7]),(z,fz[7]))]; bad+=sorted(c[0](t,set()))!=sorted(c[1](t,set()))
    print('порча будущего: проверено',n,', изменилось',bad)
