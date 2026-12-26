# Второй способ, без panel.py и model.py: простое правило целиком с сырых файлов, у многошаговой — прибыль по записанным решениям.
# python3 -I code/check.py train|test
import csv,glob,os,sys,re,json,datetime as dt
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); part=sys.argv[1]; T=['train'] if part=='train' else ['train','test']; A,B=(('2021-01-01','2023-12-31') if part=='train' else ('2024-01-01','2026-12-20')); one=dt.timedelta(1); d_=dt.date.fromisoformat
stable={'USDC','BUSD','TUSD','USDP','DAI','FDUSD','UST','USTC','EUR','GBP','PAXG','XAUT','USD1','RLUSD','USDE','XUSD','BFUSD','AEUR'}
perp={}; spot={}
for t in T:
    for f in glob.glob(f'{R}/data/{t}/perp_*.csv'):
        s=os.path.basename(f)[5:-4]
        if s[:-4] in stable: continue
        for r in csv.DictReader(open(f)): perp.setdefault(s,{})[r['date']]=(float(r['close']),float(r['high']),float(r['quote']))
        g=f.replace('perp_','spot_')
        if os.path.exists(g):
            m=re.match(r'^(10+)[A-Z]',s); k=int(m.group(1)) if m else 1
            for r in csv.DictReader(open(g)): spot.setdefault(s,{})[r['date']]=(float(r['close'])*k,float(r['quote']))
fund={}
for t in T:
    for f in glob.glob(f'{R}/data/{t}/fund_*.csv'):
        s=os.path.basename(f)[5:-4]
        for r in csv.DictReader(open(f)): d=dt.datetime.fromtimestamp((int(r['time'])-60000)/1000,dt.UTC).date().isoformat(); q=fund.setdefault(s,{}); q[d]=q.get(d,0)+float(r['rate'])
rf={}; last=0
for r in csv.DictReader(open(f'{R}/data/dtb3.csv')):
    if r['DTB3'] not in ('','.'): rf[r['observation_date']]=float(r['DTB3'])/36000
def rate(day):      # известная накануне
    x=d_(day)-one
    while x.isoformat() not in rf: x-=one
    return rf[x.isoformat()]
def members(first):
    D=[(d_(first)-one*i).isoformat() for i in range(1,31)]; v={}
    for s in perp:
        if s in spot and all(x in perp[s] and x in spot[s] for x in D): v[s]=sum(min(perp[s][x][2],spot[s][x][1]) for x in D)
    return set(sorted(v,key=lambda s:-v[s])[:20])
def pnl(choose):
    pos={}; tot=0.; d=d_(A); U=None; c=.0018; u=(2/3)/5; n=0
    while d<=d_(B):
        x=d.isoformat(); y=(d-one).isoformat(); U=members(x[:8]+'01') if U is None or x[8:]=='01' else U; S=choose(x,U,pos); g=0.
        for s in list(pos):
            if s not in S: g-=u*c*perp[s][y][0]/pos.pop(s)[0]
        for s in S:
            if s not in pos: pos[s]=[perp[s][y][0]]*2; g-=u*c
        for s in list(pos):
            P0=perp[s][y][0]; e=pos[s]; q=P0/e[0]
            if x not in perp[s] or x not in spot.get(s,{}) or x not in fund.get(s,{}): g-=3*c*u*q; pos.pop(s); continue
            P1,H,_=perp[s][x]; f=fund[s][x]; z=(spot[s][x][0]-spot[s][y][0]-(P1-P0))/P0+f*(1+(P1/P0-1)/2)
            if H>e[1]*1.45: g-=u*q*(.05+2*c); e[1]=P1
            g+=u*q*z
            if abs(P1/e[1]-1)>.25: g-=u*c*abs(P1/e[0]-1); pos[s]=[P1,P1]
        tot+=g-len(pos)/5*rate(x); n+=1; d+=one
    return tot/n*36500
def simple(x,U,pos):
    D=[(d_(x)-one*i).isoformat() for i in range(1,8)]; y=D[0]; m={}
    for s in U:
        v=[max(-.006,min(.006,fund[s][k])) for k in D if s in fund and k in fund[s]]
        if len(v)>=4.2 and y in perp[s]: m[s]=sum(v)/len(v)
    keep=sorted([s for s in pos if s in m and m[s]>=0],key=lambda s:-m[s])[:5]; new=sorted([s for s in m if s not in pos and m[s]>=8e-4],key=lambda s:-m[s]); return keep+new[:5-len(keep)]
dec=json.load(open(f'{R}/results/decisions_{part}.json')); J=json.load(open(f'{R}/results/means_{part}.json')); s=pnl(simple); m=pnl(lambda x,U,pos: dec[x]); print('простое правило: вторая программа %.4f, основная %.4f'%(s,J['простое правило'])); print('многошаговая: вторая программа %.4f, основная %.4f'%(m,J['многошаговая'])); print('разность %.4f против %.4f'%(m-s,J['многошаговая']-J['простое правило']))
