# Списки символов в открытой выгрузке Binance (включая снятые с торгов). python3 -I code/list.py
import urllib.request,urllib.parse,re,os,json
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); B='https://s3-ap-northeast-1.amazonaws.com/data.binance.vision'
def dirs(prefix):
    out=[]; m=''
    while True:
        s=urllib.request.urlopen(f'{B}?delimiter=/&prefix={urllib.parse.quote(prefix)}&marker={urllib.parse.quote(m)}',timeout=40).read().decode()
        p=re.findall(r'<Prefix>([^<]+)</Prefix>',s)[1:]; out+=[x[len(prefix):-1] for x in p]
        n=re.search(r'<NextMarker>([^<]+)</NextMarker>',s)
        if not n: return out
        m=n.group(1)
if __name__=='__main__':
    D={k:dirs(p) for k,p in (('fund','data/futures/um/monthly/fundingRate/'),('perp','data/futures/um/monthly/klines/'),('spot','data/spot/monthly/klines/'))}
    json.dump(D,open(f'{R}/data/symbols.json','w')); print({k:len(v) for k,v in D.items()})
    f=[s for s in D['fund'] if s.endswith('USDT')]; print('фьючерсы USDT со ставкой',len(f),'из них со спотом',sum(s in set(D['spot']) for s in f)); print([s for s in f if s not in set(D['spot'])][:60])
