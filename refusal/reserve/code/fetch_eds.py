# Датские ряды и обычная цена Германии: Energi Data Service. python3 -I code/fetch_eds.py ; сервер ограничивает частоту, программа ждёт сама
import json,os,re,subprocess,time,urllib.parse as up
E=os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),'data','eds'); os.makedirs(E,exist_ok=True); U='https://api.energidataservice.dk/dataset/'
def get(name,ds,a,b,cols,area=None):
    f=f'{E}/{name}.json'
    if os.path.exists(f): return
    q={'limit':'0','start':a,'end':b,'columns':cols,'sort':'HourUTC asc'}
    if area: q['filter']=json.dumps({'PriceArea':area})
    for _ in range(20):
        t=subprocess.run(['curl','-sS','-m','200',U+ds+'?'+up.urlencode(q,quote_via=up.quote)],capture_output=True,text=True).stdout
        if '"records"' in t: open(f,'w').write(t); print(name,len(t)); time.sleep(8); return
        w=re.search(r'in (\d+) sec',t); time.sleep(int(w.group(1))+3 if w else 60)
    raise SystemExit('не скачано: '+name)
get('de','Elspotprices','2014-01-01','2019-01-01','HourUTC,SpotPriceEUR',['DE'])
get('spot','Elspotprices','2000-01-01','2025-01-01','HourUTC,PriceArea,SpotPriceDKK',['DK1','DK2'])
for n,a,b in (('dk_a','2000-01-01','2013-01-01'),('dk_b','2013-01-01','2025-01-01')): get(n,'RegulatingBalancePowerdata',a,b,'HourUTC,PriceArea,mFRRUpActBal,BalancingPowerPriceUpDKK')
for i in (1,2): get(f'cap{i}',f'MfrrReservesDK{i}','2000-01-01','2025-01-01','HourUTC,mFRR_UpPriceDKK,mFRR_UpPurchased')
