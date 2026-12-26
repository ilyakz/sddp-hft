# Списки принятых заявок недельных аукционов вторичного резерва (SRL). python3 -I code/fetch_bids.py
import subprocess,os
from concurrent.futures import ThreadPoolExecutor
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def get(l):
    w,i,_=l.strip().split(';'); f=f'{R}/data/bids/{w}.csv'
    if os.path.exists(f): return 0
    b=subprocess.run(['curl','-sSL','-m','40',f'https://www.regelleistung.net/ext/tender/results/download/{i}/ERG'],capture_output=True).stdout
    if b'DATUM' not in b[:20]: return 1
    open(f,'wb').write(b); return 0
with ThreadPoolExecutor(4) as ex: print('не скачано',sum(ex.map(get,open(f'{R}/data/srl_ids.csv'))))
