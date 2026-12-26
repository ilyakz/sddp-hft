import csv,sys
key=lambda r:(*r[:10],r[-1]); A,B=({key(r):r for r in map(lambda r:tuple(r.values()),csv.DictReader(open(f)))} for f in sys.argv[1:3])
d=max((abs(float(x)-float(y)) for k in A if k in B for x,y in zip(A[k][10:-1],B[k][10:-1])),default=None); print('строк',len(A),len(B),'ключи совпали',A.keys()==B.keys(),'наибольшее расхождение',d)
