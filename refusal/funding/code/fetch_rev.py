# То же, что fetch.py fund, но с конца списка: вдвое быстрее и в пределах ограничения сервера
import sys,os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from fetch import *
part=sys.argv[1]
for s in reversed(open(f'{R}/data/{part}/need.txt').read().split()): fund((s,part))
