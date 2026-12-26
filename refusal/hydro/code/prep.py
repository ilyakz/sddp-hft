# Сводит четвертичасовые данные в одну строку на сутки. python3 -I code/prep.py train|test
# s1..s6 — средняя обычная цена в шести группах по 1/6 суток, от дорогих к дешёвым; n1..n10 — часы, когда вызов равен 5j МВт (объём округлён до 5, предел 50);
# b1..b10 — сумма (цена вызова x часы) в этих часах; k — средняя плата за готовность, евро за МВт в час; w — приток, доля среднего за обучающий год.
import csv,os,sys,collections as C,datetime as dt
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
f=lambda s: float(s.replace(',','.')) if s not in ('',None) else None
RIVER={'SE1':17,'SE2':2238,'SE3':654,'SE4':20002}
SPAN={'train':('2025-03-04','2026-02-28',[f'2025-{m:02d}' for m in range(3,13)]+['2026-01','2026-02']),'test':('2026-03-01','2026-12-20',[f'2026-{m:02d}' for m in range(2,13)])}
def main(part):
    a0,a1,M=SPAN[part]; eam=C.defaultdict(lambda:C.defaultdict(dict)); cm=C.defaultdict(lambda:C.defaultdict(list))
    for m in M:
        for r in csv.DictReader(open(f'{R}/data/mimer/eam_{m}.csv',encoding='utf-8-sig'),delimiter=';'):
            z=r.get('Elområde') or ''
            if z[:2]=='SN':
                p=r['Period']; eam['SE'+z[2]][p[:10]][p[11:16]]=((f(r['mFRR Upp Volym SA (MW)']) or 0)+(f(r['mFRR Upp Volym DA (MW)']) or 0),f(r['mFRR Upp Pris']))
        for r in csv.DictReader(open(f'{R}/data/mimer/cm_{m}.csv',encoding='utf-8-sig'),delimiter=';'):
            z=r.get('Elområde') or ''
            if z[:2]=='SN': cm['SE'+z[2]][r['Period'][:10]].append(f(r['mFRR Upp Pris (EUR/MW)']) or 0.0)
    for a in RIVER:
        fl={}; 
        for l in open(f'{R}/data/smhi/{RIVER[a]}.csv',encoding='utf-8-sig'):
            q=l.split(';')
            if len(q)>2 and len(q[0])==10 and q[0][4]=='-' and q[1]: fl[q[0]]=float(q[1])
        tr=[v for d,v in fl.items() if '2025-03-01'<=d<='2026-02-28']; mean=sum(tr)/len(tr)
        sp=C.defaultdict(list)
        for m in M:
            for r in csv.DictReader(open(f'{R}/data/esett/{a}_{m}.csv')):
                if r['imb']!='' and r['diff']!='': sp[r['local'][:10]].append(float(r['imb'])-float(r['diff']))
        d=dt.date.fromisoformat(a0); end=dt.date.fromisoformat(a1); miss=[]; gap=[]; last=None
        with open(f'{R}/data/{a}_{part}.csv','w',newline='') as h:
            w=csv.writer(h); w.writerow(['date']+[f's{i}' for i in range(1,7)]+[f'n{j}' for j in range(1,11)]+[f'b{j}' for j in range(1,11)]+['k','w'])
            while d<=end:
                t=d.isoformat(); q=sorted(sp[t],reverse=True)
                if len(q)<90 or len(eam[a][t])<90: miss.append(t); d+=dt.timedelta(days=1); continue
                L=len(q)/6; s=[]
                for i in range(6):
                    lo,hi=i*L,(i+1)*L; s.append(sum(q[z]*max(0,min(hi,z+1)-max(lo,z)) for z in range(len(q)))/L)
                n=[0.0]*11; b=[0.0]*11
                for (x,p) in eam[a][t].values():
                    j=int(min(x,50)/5+.5); n[j]+=.25; b[j]+=.25*(p or 0)
                k=cm[a][t]; fw=fl.get(t,last); last=fw; t in fl or gap.append(t)
                w.writerow([t]+[f'{v:.4f}' for v in s]+[f'{v:.2f}' for v in n[1:]]+[f'{v:.4f}' for v in b[1:]]+[f'{sum(k)/max(1,len(k)):.4f}',f'{fw/mean:.5f}']); d+=dt.timedelta(days=1)
        print(a,part,'пропущено суток:',miss,'; приток взят за прошлые сутки:',gap)
main(sys.argv[1])
