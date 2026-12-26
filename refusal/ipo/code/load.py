# Чтение таблицы размещений Индии. Kaggle, karanammithul/ipo-data-india-2010-2025, лицензия CC0. Без аргумента печатает только годы до 2019.
import zipfile,re,os,datetime as dt,xml.etree.ElementTree as ET
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); NS={'a':'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
def sheet(path):
    z=zipfile.ZipFile(path); ss=[]
    if 'xl/sharedStrings.xml' in z.namelist(): ss=[''.join(t.text or '' for t in s.iter('{%s}t'%NS['a'])) for s in ET.fromstring(z.read('xl/sharedStrings.xml'))]
    out=[]
    for row in ET.fromstring(z.read('xl/worksheets/sheet1.xml')).iter('{%s}row'%NS['a']):
        d={}
        for c in row:
            v=c.find('a:v',NS); i=c.find('a:is',NS); col=re.match(r'[A-Z]+',c.get('r')).group(0); x=v.text if v is not None else (''.join(t.text or '' for t in i.iter('{%s}t'%NS['a'])) if i is not None else None)
            d[col]=ss[int(x)] if c.get('t')=='s' and x is not None else x
        out.append(d)
    return out
def num(x):
    try: return float(str(x).replace(',','').strip())
    except (TypeError,ValueError): return None
def date(x):
    f=num(x)
    if f is not None: return dt.date(1899,12,30)+dt.timedelta(int(f))
    for p in ('%d/%m/%y','%d/%m/%Y','%Y-%m-%d','%d-%m-%Y','%d %b %Y','%b %d, %Y'):
        try: return dt.datetime.strptime(x.strip(),p).date()
        except (ValueError,AttributeError): pass
def india(path=None):
    S=sheet(path or f'{R}/data/india_kaggle.xlsx'); h=S[0]; return h,S[1:]
