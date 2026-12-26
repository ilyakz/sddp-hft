# Многоэтапная оценка: J(π_R) - V* <= E Σ δ_t, где δ_t — на сколько принудительное исполнение хуже выбранного моделью, по её же функции ценности. Тождество: J(π_R) - V_R(0) = E Σ δ_t
import numpy as np
rng=np.random.default_rng(5); worst=0; bad=0; sh=[]
for _ in range(300):
    T=5; NR=9; NV=4; S=rng.integers(2,5); p=rng.dirichlet(np.ones(S)); x=rng.integers(0,NV,(T,S)); c=rng.normal(0,1,(T,S)); spot=rng.normal(0,1,(T,S)); pay=rng.uniform(0,.4); short=3.
    # состояние (запас R, заявка v); выбор: продать g из запаса, новая заявка v'
    def step(t,R,v,s,F,V):
        need=max(0,F-R); R2=max(0,R-F); best=1e9; arg=None
        for g in range(R2+1):
            for v2 in range(NV):
                z=c[t,s]*F+short*need-spot[t,s]*g-pay*v2+V[min(NR-1,R2-g+1),v2]
                if z<best-1e-12: best=z; arg=(min(NR-1,R2-g+1),v2)
        return best,arg
    def solve(opt):
        V=np.zeros((T+1,NR,NV))
        for t in range(T-1,-1,-1):
            for R in range(NR):
                for v in range(NV):
                    for s in range(S):
                        m=min(v,x[t,s]); V[t,R,v]+=p[s]*min(step(t,R,v,s,F,V[t+1])[0] for F in (range(m+1) if opt else [m]))
        return V
    VT=solve(False); VR=solve(True)
    J=np.zeros((T+1,NR,NV)); D=np.zeros((T+1,NR,NV))         # политика отказа с принудительным исполнением и сумма δ
    for t in range(T-1,-1,-1):
        for R in range(NR):
            for v in range(NV):
                for s in range(S):
                    m=min(v,x[t,s]); z,(R2,v2)=step(t,R,v,s,m,VR[t+1]); now=z-VR[t+1,R2,v2]; low=min(step(t,R,v,s,F,VR[t+1])[0] for F in range(m+1)); J[t,R,v]+=p[s]*(now+J[t+1,R2,v2]); D[t,R,v]+=p[s]*(z-low+D[t+1,R2,v2])
    worst=max(worst,abs(J[0]-VR[0]-D[0]).max()); bad+=(J[0]-VT[0]>D[0]+1e-9).any() or (VR[0]>VT[0]+1e-9).any(); sh.append(((J[0]-VT[0]).sum()/max(1e-9,D[0].sum())))
print('тождество, наибольшая ошибка',worst,'; нарушений оценки',bad,'из 300; потеря в долях оценки: медиана',round(float(np.median(sh)),2))
