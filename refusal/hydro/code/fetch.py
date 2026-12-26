# Скачивает открытые данные. Запуск: python3 -I code/fetch.py mimer|esett ГГГГ-ММ ГГГГ-ММ (месяцы включительно); python3 -I code/fetch.py smhi
import sys,os,json,csv,time,datetime as dt,subprocess,urllib.parse as up
ROOT=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def months(a,b):
    y,m=map(int,a.split('-')); Y,M=map(int,b.split('-'))
    while (y,m)<=(Y,M):
        n=(y+(m==12),m%12+1); yield dt.date(y,m,1),dt.date(n[0],n[1],1); y,m=n
def curl(url,out,extra=()):
    for i in range(4):
        r=subprocess.run(['curl','-sSL','-m','90',*extra,'-o',out,'-w','%{http_code}',url],capture_output=True,text=True)
        if r.stdout.strip()=='200': return
        time.sleep(3*(i+1))
    raise SystemExit(f'не скачано: {url} {r.stdout} {r.stderr}')
def mimer(a,b):
    for prod,name in (('ManualFrequencyRestorationReserveActivationCM','eam'),('ManualFrequencyRestorationReserveCM','cm')):
        for s,e in months(a,b):
            f=f'{ROOT}/data/mimer/{name}_{s:%Y-%m}.csv'
            if os.path.exists(f): continue
            q='&'.join(f'{k}={up.quote(v)}' for k,v in (('periodFrom',f'{s:%m/%d/%Y} 00:00:00'),('periodTo',f'{e:%m/%d/%Y} 00:00:00'),('ConstraintAreaId','0')))
            curl(f'https://mimer.svk.se/{prod}/DownloadText?{q}',f+'.part'); os.rename(f+'.part',f); time.sleep(.5)
MBA={'SE1':'10Y1001A1001A44P','SE2':'10Y1001A1001A45N','SE3':'10Y1001A1001A46L','SE4':'10Y1001A1001A47J'}
def esett(a,b):
    ip=subprocess.run(['dig','@1.1.1.1','+short','api.opendata.esett.com'],capture_output=True,text=True).stdout.split()[-1]
    ex=('--resolve',f'api.opendata.esett.com:443:{ip}')
    for ar,m in MBA.items():
        for s,e in months(a,b):
            f=f'{ROOT}/data/esett/{ar}_{s:%Y-%m}.csv'
            if os.path.exists(f): continue
            s0=s-dt.timedelta(days=1)   # запас на сдвиг часового пояса
            q=f'start={s0}T00%3A00%3A00.000Z&end={e}T00%3A00%3A00.000Z&mba={m}'
            curl(f'https://api.opendata.esett.com/EXP14/Prices?{q}',f+'.json',ex); d=json.load(open(f+'.json'))
            with open(f,'w',newline='') as h:
                w=csv.writer(h); w.writerow(['local','utc','imb','diff','up','down','dir'])
                for x in d:
                    if x['timestamp'][:7]==f'{s:%Y-%m}': w.writerow([x['timestamp'],x['timestampUTC'],x['imblSalesPrice'],x['imblSpotDifferencePrice'],x['upRegPrice'],x['downRegPrice'],x['mainDirRegPowerPerMBA']])
            os.remove(f+'.json'); time.sleep(.3)
def smhi():
    for n in (17,2238,654,20002):    # Räktfors, Sorsele 2, Ersbo, Emsfors: RIVER в prep.py
        curl(f'https://opendata-download-hydroobs.smhi.se/api/version/1.0/parameter/1/station/{n}/period/corrected-archive/data.csv',f'{ROOT}/data/smhi/{n}.csv')
if __name__=='__main__':
    for d in ('mimer','esett','smhi'): os.makedirs(f'{ROOT}/data/{d}',exist_ok=True)
    {'mimer':mimer,'esett':esett,'smhi':smhi}[sys.argv[1]](*sys.argv[2:4])
