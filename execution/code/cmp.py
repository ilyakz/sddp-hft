import sys,csv,glob,collections,math
# Среднее по окнам (покупка и продажа усреднены) и разность с правилом-эталоном
def load(paths):
    c=collections.defaultdict(lambda: collections.defaultdict(dict)); extra=collections.defaultdict(list)
    for p in paths:
        for r in csv.DictReader(open(p,encoding='utf8')):
            c[r['strat']][(r['day'],float(r['T0']))].setdefault(int(r['side']),[]).append(float(r['cost_bp'])); extra[r['strat']].append((float(r['passive'])/float(r['Q']),float(r['done']),float(r['tau_mean'])))
    return {s:{k:sum(sum(x)/len(x) for x in v.values())/2 for k,v in w.items() if len(v)==2} for s,w in c.items()},extra
def ms(x): n=len(x);m=sum(x)/n;return m,math.sqrt(sum((a-m)**2 for a in x)/(n-1)/n),n
if __name__=='__main__':
    ref=sys.argv[1];c,e=load(sys.argv[2:])
    for s,w in c.items():
        m,se,n=ms(list(w.values())); keys=[k for k in w if k in c[ref]]
        d,ds,_=ms([w[k]-c[ref][k] for k in keys]) if s!=ref else (0,0,0)
        q=[sum(x[i] for x in e[s])/len(e[s]) for i in range(3)]
        print(f'{s:18s} {m:6.3f} ± {se:.3f} (n={n})  минус {ref}: {d:+.3f} ± {ds:.3f}  пассивно {q[0]:.3f}  время {q[1]:.0f} с  решение {1000*q[2]:.0f} мс')
