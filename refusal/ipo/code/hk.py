# Гонконг 2026, описательно: простое среднее хода первого дня против взвешенного по настоящей доле заявок на один лот, получивших акции.
# Одна страница hkipotool.com/en/history/, открыта 26.12.2026; таблица не распространяется. python3 -I code/hk.py ФАЙЛ.html
import re,html,sys,numpy as np
s=open(sys.argv[1],encoding='utf8',errors='ignore').read(); X=[]; miss=0
for x in re.split(r'(?=<[a-z]+[^>]*data-code="\d{5}")',s):
    if 'data-status="listed"' not in x[:1500]: continue
    t=re.sub(r'(\|\s*)+','|',html.unescape(re.sub(r'<[^>]+>','|',re.sub(r'\s+',' ',x)))); a=re.search(r'One-lot allotment \|([\d.]+)%',t); g=re.search(r'data-debut="(-?[\d.]+)"',x); m=re.search(r'data-listing="(\d{4}-\d\d)',x); c=re.search(r'data-code="(\d+)"',x).group(1)
    if a and g: X.append((c,m.group(1),float(a.group(1))/100,float(g.group(1))))
    else: miss+=1
X=list({x[0]:x for x in X}.values()); p=np.array([x[2] for x in X]); g=np.array([x[3] for x in X]); mo=sorted({x[1] for x in X}); I=[[i for i,x in enumerate(X) if x[1]==q] for q in mo]; rng=np.random.default_rng(1); pk=rng.integers(0,len(I),(10000,len(I)))
S=lambda v: np.array([v[i].sum() for i in I])[pk].sum(1); n=S(np.ones(len(g))); q=lambda b: f'[{np.percentile(b,2.5):.1f}; {np.percentile(b,97.5):.1f}]'
print('размещений',len(X),'без доли или хода',miss,mo[0],mo[-1]); print(f'простое среднее {g.mean():.1f} {q(S(g)/n)}, медиана {np.median(g):.1f}; взвешенное по доле {(p*g).sum()/p.sum():.1f} {q(S(p*g)/S(p))}; разность {g.mean()-(p*g).sum()/p.sum():.1f} {q(S(g)/n-S(p*g)/S(p))}; на заявленный лот {(p*g).mean():.2f} % {q(S(p*g)/n)}')
rk=lambda v:np.argsort(np.argsort(v)); print('ранговая связь доли и хода',round(np.corrcoef(rk(p),rk(g))[0,1],2)); [print(f'доля {a:.0%}–{b:.0%}: {((p>a)&(p<=b)).sum()} шт., средний ход {g[(p>a)&(p<=b)].mean():.1f} %') for a,b in ((0,.02),(.02,.1),(.1,.4),(.4,1.))]
