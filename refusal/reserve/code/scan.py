# Находит номера аукционов: читает только первые 700 байт каждого файла. python3 -I code/scan.py С ПО ШАГ
import subprocess,sys,os
from concurrent.futures import ThreadPoolExecutor
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def head(i):
    r=subprocess.run(['bash','-c',f'curl -sSL -m 20 "https://www.regelleistung.net/ext/tender/results/download/{i}/ERG" 2>/dev/null | head -c 700'],capture_output=True).stdout.decode('latin1').splitlines()
    if len(r)<2 or 'DATUM' not in r[0]: return i,'нет','','',''
    q=r[1].split(';'); return i,q[2],q[0],q[1],'AP' if 'ARBEITSPREIS' in r[0] else ''
if __name__=='__main__':
    a,b,s=map(int,sys.argv[1:4])
    with ThreadPoolExecutor(4) as ex, open(f'{R}/data/scan_{a}_{b}_{s}.csv','w') as f:
        for x in ex.map(head,range(a,b,s)): f.write(';'.join(map(str,x))+'\n')
