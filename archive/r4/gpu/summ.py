#!/usr/bin/env python3
"""summ.py <log> [...]: parse bench JSON lines (one object per line) and print compact tables. Run: python3 -I summ.py raw/a100_p1.log"""
import json, sys, re
def load(p):
    out = []
    for l in open(p):
        if l.startswith('{'):
            try: out.append(json.loads(re.sub(r'\bnan\b', 'NaN', re.sub(r'\binf\b', 'Infinity', l))))
            except Exception as e: out.append({'t': 'bad', 'raw': l[:120]})
    return out
def show(L, t, keys, flt=lambda d: True):
    for d in L:
        if d['t'] == t and flt(d): print(' ', t, ' '.join(f"{k}={d.get(k)}" for k in keys))
for p in sys.argv[1:]:
    L = load(p); print('==', p, len(L), 'records'); [print(' ', l.rstrip()[:200]) for l in open(p) if l.startswith('#')]
    show(L, 'start', ['mode', 'init_ms', 'gpu', 'sm', 'l2_bytes', 'mem_GB'], lambda d: d['mode'] in ('start0', 'micro'))
    show(L, 'launch', ['sched', 'launch_call_us', 'launch_sync_us', 'launch_sync_p10', 'launch_sync_p90', 'queued64_us_each'])
    show(L, 'fma', ['bits', 'tflops', 'tflops_lo', 'tflops_hi'])
    show(L, 'bw', ['kind', 'buf_bytes', 'GBps', 'GBps_lo', 'GBps_hi', 'passes', 's'])
    show(L, 'xfer', ['pinned', 'bytes', 'h2d_us', 'd2h_us', 'h2d_GBps', 'd2h_GBps'])
    show(L, 'chain', ['kind', 'table_bytes', 'gpu_ns', 'gpu_ns_lo', 'gpu_ns_hi', 'cpu_ns', 'cpu_ns_lo', 'cpu_ns_hi', 'ratio'])
    show(L, 'lanes_cpu', ['mat', 'n', 'nnz', 'F', 'nslev', 'sumlevmax', 'cpu1_s', 'cpu1_s_lo', 'cpu1_s_hi', 'cpu1_ns_per_pair', 'cpu8lanes_ns_per_pairlane'])
    show(L, 'lanes', ['mat', 'kern', 'layout', 'W', 's', 's_lo', 's_hi', 'rel_T1', 'ps_per_pairlane', 'vs_cpu1', 'mism'])
    show(L, 'lanes_skip', ['mat', 'kern', 'layout', 'W', 'why', 'pred_s'])
    show(L, 'solve_cpu', ['mat', 'n', 'pairsU', 'ulevels', 'pan_levels', 'inv_levels', 'supernodes', 'widest_sn', 'cpu1_s', 'cpu1_pairs_per_s', 'cpu8rhs_pairs_per_s'])
    show(L, 'solve', ['mat', 'form', 'W', 's', 's_lo', 's_hi', 'levels', 'us_per_level', 'pair_rhs_per_s', 'vs_cpu1', 'maxrel'])
    show(L, 'mos_cpu', ['prec', 'stages', 'cpu1_ns_per_inst', 'threads', 'cpuN_ns_per_inst', 'cpuN_lo', 'cpuN_hi'])
    show(L, 'mos', ['prec', 'n', 'kernel_us', 'roundtrip_us', 'roundtrip_us_lo', 'roundtrip_us_hi', 'empty_us', 'gpu_ns_per_inst', 'cpu1_over_gpu_kernel', 'cpu1_over_gpu_roundtrip', 'cpuN_over_gpu_roundtrip', 'maxrel'])
    show(L, 'gemm', ['kind', 'tag', 'n', 'status', 's', 's_lo', 's_hi', 'gflops', 'gops', 'probe_relerr'])
    show(L, 'error', ['line', 'msg']); show(L, 'bad', ['raw'])
