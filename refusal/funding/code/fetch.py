# Дневные свечи (00:00 UTC) фьючерса и спота и ставки финансирования Binance. python3 -I code/fetch.py klines|fund train|test
import json,os,sys,time,csv,re,subprocess,datetime as dt
from concurrent.futures import ThreadPoolExecutor
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); ms=lambda s:int(dt.datetime.fromisoformat(s+'T00:00:00+00:00').timestamp()*1000)
SPAN={'train':('2019-09-01','2024-01-01'),'test':('2024-01-01','2026-12-26')}
def get(u):
    for i in range(6):
        r=subprocess.run(['curl','-sS','-m','30','-w','\n%{http_code}',u],capture_output=True,text=True); b,_,c=r.stdout.rpartition('\n')
        if c=='200': return json.loads(b)
        if c in ('400','404'): return None                       # такого символа нет
        time.sleep(65 if c in ('429','418') else 3)
    raise SystemExit('не отвечает '+u+' '+c)
def spot_name(s,S):      # 1000PEPEUSDT -> (PEPEUSDT, 1000)
    if s in S: return s,1
    m=re.match(r'^(10+)([A-Z].*)$',s)
    return (m.group(2),int(m.group(1))) if m and m.group(2) in S else (None,0)
def kl(base,sym,a,b,lim):
    out=[]; t=a
    while t<b:
        d=get(f'{base}?symbol={sym}&interval=1d&limit={lim}&startTime={t}&endTime={b-1}')
        if not d: break
        out+=d; 
        if len(d)<lim: break
        t=d[-1][0]+86400000
    return out
def save(f,d):
    with open(f,'w',newline='') as h:
        w=csv.writer(h); w.writerow(['date','open','high','low','close','quote']); [w.writerow([dt.datetime.fromtimestamp(x[0]/1000,dt.UTC).date(),x[1],x[2],x[3],x[4],x[7]]) for x in d]
def one(j):
    s,sp,part=j; a,b=map(ms,SPAN[part]); f=f'{R}/data/{part}/perp_{s}.csv'
    if os.path.exists(f): return 0
    p=kl('https://fapi.binance.com/fapi/v1/klines',s,a,b,1500); time.sleep(.25)
    if not p: open(f,'w').write('date,open,high,low,close,quote\n'); return 0
    save(f'{R}/data/{part}/spot_{s}.csv',kl('https://api.binance.com/api/v3/klines',sp,a,b,1000)); save(f,p); return 1
def fund(j):
    s,part=j; a,b=map(ms,SPAN[part]); f=f'{R}/data/{part}/fund_{s}.csv'
    if os.path.exists(f): return 0
    out=[]; t=a
    while True:
        d=get(f'https://fapi.binance.com/fapi/v1/fundingRate?symbol={s}&startTime={t}&endTime={b-1}&limit=1000'); time.sleep(1.3)      # предел сервера 500 запросов за 5 минут
        if not d: break
        out+=[(x['fundingTime'],x['fundingRate']) for x in d]
        if len(d)<1000: break
        t=d[-1]['fundingTime']+1
    with open(f+'.part','w') as h: h.write('time,rate\n'); [h.write(f'{x},{y}\n') for x,y in out]
    os.rename(f+'.part',f); return len(out)
if __name__=='__main__':
    what,part=sys.argv[1:3]; os.makedirs(f'{R}/data/{part}',exist_ok=True); D=json.load(open(f'{R}/data/symbols.json')); S=set(D['spot'])
    if what=='klines':
        J=[(s,spot_name(s,S)[0],part) for s in D['fund'] if s.endswith('USDT') and spot_name(s,S)[0]]
        with ThreadPoolExecutor(3) as ex: print('символов со спотом',len(J),'с историей',sum(ex.map(one,J)))
    else:
        n=[(s,part) for s in open(f'{R}/data/{part}/need.txt').read().split()]
        for i,j in enumerate(n): fund(j)
        print('ставки скачаны',len(n))
