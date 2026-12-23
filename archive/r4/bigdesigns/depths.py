"""Column and supernodal dependency depth of the full matrix (exact counts) for cached designs and replica decks.
Run: python3 -I depths.py <cache name | replica:<family>>[:AMD|:ND] ..."""
import sys, os, pickle
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
HERE = os.path.dirname(os.path.abspath(__file__))
for arg in sys.argv[1:]:
    hows = ('AMD', 'ND')
    if arg.endswith(':ND'): hows = ('ND',); arg = arg[:-3]
    if arg.startswith('replica:'):
        import cal_espice; M = cal_espice.build(arg.split(':')[1], 10000); alpha = 1e12
    else: M = pickle.load(open(f'{HERE}/cache_{arg}.pkl', 'rb')); alpha = 2e11
    A = A_of(M, alpha)
    for h in hows: print(row(arg, exact_stats(A, h), A.nnz))
