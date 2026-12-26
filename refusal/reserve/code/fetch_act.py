# Вызванный резерв по четвертям часа, Германия: официальная выгрузка netztransparenz.de. python3 -I code/fetch_act.py ГОД...
import sys,os,json,base64,subprocess,urllib.parse as up,time
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
P={'afrr':(1,'Aktivierte aFRR qualitätsgesichert','NrvSaldo/aktiviertesrl/qualitaetsgesichert'),'mfrr':(17,'Aktivierte mFRR qualitätsgesichert','NrvSaldo/aktiviertemrl/qualitaetsgesichert')}
def url(p,a,b):
    i,t,r=P[p]; s={"DataType":20,"ProduktId":i,"CultureName":"de-DE","Title":t,"DiagramType":"line","TimeInterval":15,"DataUnit":"MW","CsvColumns":["50Hertz","Amprion","TenneT TSO","TransnetBW"],"TsoIds":[0,1,2,3,4],"NrvDirection":3,"WebApiRoute":r,"WebApiBaseUri":"https://lotes-UNB-svc-netzt.corp.transmission-it.de/StatistikApi/"}
    q=json.dumps({"LocalFrom":a,"LocalTo":b,"ResultTimeZone":"utc","Settings":s},ensure_ascii=False).encode(); return 'https://www.netztransparenz.de/DesktopModules/LotesCharts/CsvDownloadHandler.ashx?request='+up.quote(base64.b64encode(q).decode(),safe='')
if __name__=='__main__':
    os.makedirs(f'{R}/data/act',exist_ok=True)
    for y in sys.argv[1:]:
        for p in P:
            f=f'{R}/data/act/{p}_{y}.csv'
            if os.path.exists(f): continue
            c=subprocess.run(['curl','-sSL','-m','100','-o',f+'.part','-w','%{http_code} %{size_download}',url(p,f'{y}-01-01',f'{int(y)+1}-01-01')],capture_output=True,text=True).stdout; print(p,y,c)
            if c.startswith('200') and os.path.getsize(f+'.part')>10000: os.rename(f+'.part',f)
            time.sleep(1)
