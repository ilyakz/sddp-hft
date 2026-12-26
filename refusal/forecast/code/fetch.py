# Скачивает открытые данные. python3 -I code/fetch.py eds|meteo|other train|test
# train: по 31.12.2025, test: 2026 год. Проверочный период скачивается только после записи плана.
import sys,os,json,csv,time,subprocess,urllib.parse as up
ROOT=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); RAW=ROOT+'/data/raw'
def get(url,out,tries=8):
    for i in range(tries):
        r=subprocess.run(['curl','-sS','-m','170','-o',out+'.part','-w','%{http_code}',url],capture_output=True,text=True)
        if r.stdout.strip()=='200': os.rename(out+'.part',out); return
        t=open(out+'.part').read(200) if os.path.exists(out+'.part') else ''; print('повтор',r.stdout,t[:120],flush=True); time.sleep(320 if r.stdout.strip()=='429' else 20)
    raise SystemExit('не скачано '+url)
def eds(ds,cols,a,b,name,flt=None):
    f=f'{RAW}/{name}.csv'
    if os.path.exists(f): return
    q=f'https://api.energidataservice.dk/dataset/{ds}?limit=0&start={a}&end={b}&columns={",".join(cols)}&sort='+up.quote(f'{cols[0]} asc')
    if flt: q+='&filter='+up.quote(json.dumps(flt))
    get(q,f+'.json'); R=json.load(open(f+'.json'))['records']
    with open(f,'w',newline='') as h:
        w=csv.writer(h); w.writerow(cols); [w.writerow(['' if x.get(c) is None else x[c] for c in cols]) for x in R]
    os.remove(f+'.json'); print(name,len(R),R[0][cols[0]],R[-1][cols[0]],flush=True); time.sleep(20)
A={'PriceArea':['DK1','DK2']}; Z={'PriceArea':['DK1','DK2','DE','NO2','SE3','SE4']}
SA=['TimeUTC','TimeDK','PriceArea','TotalmFRRUpMW','mFRRSAUpEUR','mFRRDAUpEUR','mFRROfferedUpMW']
CM=['TimeUTC','TimeDK','PriceArea','UpDemandMW','UpProcuredMW','UpPriceEUR']
P={'dk1w':(56.0,8.5),'nsea':(55.5,7.8),'katt':(56.7,11.5),'dk2':(55.3,11.8),'den':(53.8,9.0),'dee':(52.9,12.6),'des':(48.8,11.2),'nos':(59.5,7.2),'ses':(57.0,14.5)}
def meteo(a,b,tag):
    for m in ('gfs_seamless','ecmwf_ifs025'):
        for p,(la,lo) in P.items():
            f=f'{RAW}/w_{tag}_{m}_{p}.csv'
            if os.path.exists(f): continue
            V=[f'{v}_previous_day{n}' for v in ('wind_speed_10m','shortwave_radiation','temperature_2m') for n in range(2,8)]
            get(f'https://previous-runs-api.open-meteo.com/v1/forecast?latitude={la}&longitude={lo}&hourly={",".join(V)}&start_date={a}&end_date={b}&models={m}',f+'.json'); h=json.load(open(f+'.json'))['hourly']
            with open(f,'w',newline='') as g:
                w=csv.writer(g); w.writerow(['utc']+[v.replace('_previous_day','_') for v in V]); [w.writerow([t]+['' if h[v][i] is None else h[v][i] for v in V]) for i,t in enumerate(h['time'])]
            os.remove(f+'.json'); print(tag,m,p,len(h['time']),flush=True); time.sleep(12)
if __name__=='__main__':
    k,part=sys.argv[1:3]
    if k=='eds' and part=='train':
        eds('MfrrEnergyActivationMarket',SA,'2025-03-04','2026-01-01','eam_train',A)
        eds('Elspotprices',['HourUTC','HourDK','PriceArea','SpotPriceEUR'],'2023-11-01','2025-10-01','spot_a',Z)
        eds('DayAheadPrices',['TimeUTC','TimeDK','PriceArea','DayAheadPriceEUR'],'2025-10-01','2026-01-01','spot_b',Z)
        eds('mFRRCapacityMarket',CM,'2024-09-01','2026-01-01','cm_train',A)
        eds('ProductionConsumptionSettlement',['HourUTC','HourDK','PriceArea','GrossConsumptionMWh'],'2024-01-01','2026-01-01','load_train',A)
    if k=='eds' and part=='test':
        eds('MfrrEnergyActivationMarket',SA,'2026-01-01','2026-12-21','eam_test',A); eds('DayAheadPrices',['TimeUTC','TimeDK','PriceArea','DayAheadPriceEUR'],'2026-01-01','2026-12-27','spot_c',Z); eds('mFRRCapacityMarket',CM,'2026-01-01','2026-12-21','cm_test',A)
    if k=='meteo': meteo(*(('2024-02-05','2025-12-31','train') if part=='train' else ('2026-01-01','2026-12-26','test')))
    if k=='other':
        get('https://data.cityofchicago.org/resource/6iiy-9s97.json?$limit=5000&$order=service_date&$where='+up.quote("service_date >= '2022-01-01T00:00:00' AND service_date < '2026-01-01T00:00:00'"),RAW+'/cta.json')
