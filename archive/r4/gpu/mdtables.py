#!/usr/bin/env python3
"""mdtables.py: markdown tables for REPORT.md from raw/*.log (bench JSON lines).
Run: python3 -I mdtables.py > tables.md      Cards are taken from the file names in CARDS below."""
import json, re, math, os
HERE = os.path.dirname(os.path.abspath(__file__))
CARDS = [('A100', ['a100_p1.log', 'a100_p2.log', 'a100_p3.log', 'a100_p4.log']), ('H100', ['h100_full.log']), ('L4', ['l4_full.log'])]
D = {}
for card, files in CARDS:
    L = []
    for f in files:
        p = os.path.join(HERE, 'raw', f)
        if not os.path.exists(p): continue
        for l in open(p):
            if l.startswith('{'):
                try: L.append(json.loads(re.sub(r'-?\bnan\b', 'NaN', re.sub(r'\binf\b', 'Infinity', l))))
                except Exception: pass
    if L: D[card] = L
cards = list(D)
def sel(card, t, last=True, **kw):
    r = [d for d in D[card] if d['t'] == t and all(d.get(k) == v for k, v in kw.items())]
    return r
def one(card, t, **kw):
    r = sel(card, t, **kw); return r[-1] if r else None
def f(x, n=3):
    if x is None or (isinstance(x, float) and math.isnan(x)): return 'n/a'
    return f'{x:.{n}g}'
def row(*c): print('| ' + ' | '.join(str(x) for x in c) + ' |')
def head(*c): row(*c); row(*['---'] * len(c))

print('### T1. Card, driver, start, launch\n'); head('Quantity', *cards)
row('Device (driver API name)', *[one(c, 'start')['gpu'] + f", {one(c,'start')['sm']} SMs, L2 {one(c,'start')['l2_bytes']/2**20:.0f} MiB" for c in cards])
row('First CUDA call in a fresh process, ms (each process; median of n)', *[(lambda v: f"{sorted(v)[len(v)//2]:.0f} (min {min(v):.0f}, max {max(v):.0f}, n={len(v)})")([d['init_ms'] for d in sel(c, 'start') if d['mode'] == 'start0']) for c in cards])
for sched in ('spin', 'yield', 'block'):
    row(f'Empty launch call / launch + sync, {sched}, us (p10 to p90 of the round trip)', *[(lambda d: f"{d['launch_call_us']:.2f} / {d['launch_sync_us']:.2f} ({d['launch_sync_p10']:.2f} to {d['launch_sync_p90']:.2f})" if d else 'n/a')(one(c, 'launch', sched=sched)) for c in cards])
row('Each of 64 queued empty launches, us (spin)', *[f"{one(c,'launch',sched='spin')['queued64_us_each']:.2f}" for c in cards])

print('\n### T2. Multiply-add rate (2 flops per FMA, 8 chains per thread, 1,048,576 threads)\n'); head('Quantity', *cards)
for b in (64, 32):
    row(f'FP{b} TFLOP/s, median (min to max of 5)', *[(lambda d: f"{d['tflops']:.2f} ({d['tflops_lo']:.2f} to {d['tflops_hi']:.2f})")(one(c, 'fma', bits=b)) for c in cards])
row('FP64 : FP32', *[f"1 : {one(c,'fma',bits=32)['tflops']/one(c,'fma',bits=64)['tflops']:.2f}" for c in cards])

print('\n### T3. Read and copy rate against buffer size, GB/s of traffic (copy counts read plus write; corrected stride)\n'); head('Buffer per array', *[f'{c} read' for c in cards], *[f'{c} copy' for c in cards])
sizes = sorted({d['buf_bytes'] for c in cards for d in sel(c, 'bw')})
def bw(c, kind, s):
    r = [d for d in sel(c, 'bw', kind=kind, buf_bytes=s)]
    return f"{r[-1]['GBps']:.0f}" if r else ''
for s in sizes:
    lab = f'{s/2**20:.3g} MiB' if s >= 2**20 else f'{s/2**10:.0f} KiB'
    row(lab, *[bw(c, 'read', s) for c in cards], *[bw(c, 'copy', s) if s >= 2**23 else '' for c in cards])

print('\n### T4. Host-device copies, blocking `cudaMemcpy` (GB/s; latency in us for the small sizes)\n'); head('Size, kind', *[f'{c} to device' for c in cards], *[f'{c} to host' for c in cards])
for pinned in (1, 0):
    for s in (4096, 65536, 1 << 20, 16 << 20, 256 << 20):
        def cell(c, k):
            d = one(c, 'xfer', pinned=pinned, bytes=s)
            if not d: return ''
            return f"{d[k+'_us']:.1f} us" if s <= 1 << 20 else f"{d[k+'_GBps']:.1f} GB/s"
        lab = (f'{s>>20} MiB' if s >= 1 << 20 else f'{s>>10} KiB') + (', pinned' if pinned else ', pageable')
        row(lab, *[cell(c, 'h2d') for c in cards], *[cell(c, 'd2h') for c in cards])

print('\n### T5. One GPU thread as a serial machine: ns per dependent step, card against one core of its own host\n'); head('Chain', *[f'{c} GPU / CPU (ratio)' for c in cards])
for kind, tb, lab in (('fma64', None, 'FP64 multiply-add in registers'), ('fma32', None, 'FP32 multiply-add in registers'), ('chase', 4096, 'Dependent load, 4 KiB table'), ('chase', 1 << 20, 'Dependent load, 1 MiB table'),
                      ('chase', 16 << 20, 'Dependent load, 16 MiB table'), ('chase', 128 << 20, 'Dependent load, 128 MiB table')):
    def cell(c):
        r = [d for d in sel(c, 'chain', kind=kind) if tb is None or d.get('table_bytes') == tb]
        return f"{r[-1]['gpu_ns']:.2f} / {r[-1]['cpu_ns']:.2f} ({r[-1]['ratio']:.1f}x)" if r else ''
    row(lab, *[cell(c) for c in cards])
for mat in ('sram1k', 'logic1k'):
    def cell(c):
        d = one(c, 'lanes', mat=mat, kern='serial', layout='inter', W=1); cp = one(c, 'lanes_cpu', mat=mat)
        return f"{d['s']/cp['F']*1e9:.1f} / {cp['cpu1_ns_per_pair']:.2f} ({d['s']/cp['cpu1_s']:.0f}x)" if d and cp else ''
    row(f'LU replay, one lane, `{mat}` (per multiply-subtract pair)', *[cell(c) for c in cards])

print('\n### T6. Lanes: batched refactor, level kernel, lanes of one nonzero adjacent. Seconds (median of 5; spread under 3% unless noted) and time relative to one lane\n')
for mat in ('sram1k', 'logic1k', 'sram10k', 'logic10k', 'asic100k'):
    for lay in ('inter', 'major'):
        if not any(sel(c, 'lanes', mat=mat, kern='level', layout=lay) for c in cards): continue
        cp0 = one(cards[0], 'lanes_cpu', mat=mat)
        print(f"\n`{mat}`, {'lanes adjacent' if lay == 'inter' else 'lane-major (each lane its own array)'}: n = {cp0['n']:,}, nnz(L+U) = {cp0['nnz']:,}, F = {cp0['F']:,} pairs, {cp0['nslev']} levels\n")
        head('W', *[f'{c} s (x one lane) [ps per pair-lane]' for c in cards])
        for W in (1, 4, 16, 64, 256, 1024, 4096):
            cells = []
            for c in cards:
                d = one(c, 'lanes', mat=mat, kern='level', layout=lay, W=W)
                cells.append(f"{d['s']:.4g} ({d['rel_T1']:.2f}) [{d['ps_per_pairlane']:.3g}]" if d else (lambda k: f"skipped ({k['why']})" if k else '')(one(c, 'lanes_skip', mat=mat, kern='level', layout=lay, W=W)))
            if any(cells): row(W, *cells)
        row('One CPU core, one lane, s', *[(lambda d: f"{d['cpu1_s']:.4g} ({d['cpu1_ns_per_pair']:.2f} ns per pair)" if d else '')(one(c, 'lanes_cpu', mat=mat)) for c in cards])
        row('One CPU core, 8 lanes side by side, ns per pair-lane', *[(lambda d: f"{d['cpu8lanes_ns_per_pairlane']:.3f}" if d else '')(one(c, 'lanes_cpu', mat=mat)) for c in cards])
print('\nSerial kernel (one thread replays the whole program for its lane), seconds:\n'); head('Deck, layout, W', *cards)
for mat in ('sram1k', 'logic1k'):
    for lay in ('inter', 'major'):
        for W in (1, 4, 16, 64, 256, 1024, 4096):
            cells = [(lambda d: f"{d['s']:.4g} ({d['rel_T1']:.2f})" if d else '')(one(c, 'lanes', mat=mat, kern='serial', layout=lay, W=W)) for c in cards]
            if any(cells): row(f'{mat}, {lay}, {W}', *cells)

print('\n### T7. Triangular solve with a shared factor: (nonzero, right-hand side) pairs per second; U-solve unless noted\n')
for mat in ('sram10k', 'sram10knd', 'logic10k', 'asic100k'):
    sc = one(cards[0], 'solve_cpu', mat=mat)
    if not sc: continue
    print(f"\n`{mat}`: n = {sc['n']:,}, nnz(U) off-diagonal = {sc['pairsU']:,}; levels: rows {sc['ulevels']}, 16-row panels {sc['pan_levels']}, inverted supernode blocks {sc['inv_levels']}; {sc['supernodes']:,} supernodes, widest {sc['widest_sn']}\n")
    head('Form, W', *[f'{c} s; pairs/s; x one core' for c in cards])
    for form, lab in (('Urow', 'row gather'), ('Upan16', '16-row panels'), ('Uinv16', 'inverted blocks'), ('LUrow', 'L and U, row gather')):
        for W in (1, 16, 64, 256, 1024, 4096, 16384):
            cells = [(lambda d: f"{d['s']*1e3:.3g} ms; {d['pair_rhs_per_s']:.3g}; {d['vs_cpu1']:.3g}" if d else '')(one(c, 'solve', mat=mat, form=form, W=W)) for c in cards]
            if any(cells): row(f'{lab}, {W}', *cells)
    row('One CPU core, 1 rhs: ms; pairs/s', *[(lambda d: f"{d['cpu1_s']*1e3:.3g} ms; {d['cpu1_pairs_per_s']:.3g}" if d else '')(one(c, 'solve_cpu', mat=mat)) for c in cards])
    row('One CPU core, 8 rhs side by side: pairs/s', *[(lambda d: f"{d['cpu8rhs_pairs_per_s']:.3g}" if d else '')(one(c, 'solve_cpu', mat=mat)) for c in cards])

print('\n### T8. Device-evaluation stand-in (24 stages; see text): microseconds per call and ratios\n')
for prec in ('f64', 'f32'):
    print(f'\n{prec}:\n'); head('Instances', *[f'{c} kernel us; round trip us; ns per instance; x one core (round trip); x 8 threads (round trip)' for c in cards])
    for n in (1, 16, 64, 256, 1024, 4096, 16384, 65536, 262144, 1048576):
        cells = [(lambda d: f"{d['kernel_us']:.4g}; {d['roundtrip_us']:.4g}; {d['gpu_ns_per_inst']:.3g}; {d['cpu1_over_gpu_roundtrip']:.3g}; {d['cpuN_over_gpu_roundtrip']:.3g}" if d else '')(one(c, 'mos', prec=prec, n=n)) for c in cards]
        row(f'{n:,}', *cells)
    row('Host: ns per instance, one core; 8 threads', *[(lambda d: f"{d['cpu1_ns_per_inst']:.0f}; {d['cpuN_ns_per_inst']:.0f}" if d else '')(one(c, 'mos_cpu', prec=prec)) for c in cards])
    row('Empty launch + sync in this process, us', *[(lambda d: f"{d['empty_us']:.2f}" if d else '')(one(c, 'mos', prec=prec, n=1)) for c in cards])

print('\n### T9. Dense matrix product, GFLOP/s (2n^3 over median time of 5)\n'); head('Routine, n', *cards)
for kind, tag, lab in (('dgemm', 'native', 'DGEMM native'), ('dgemm', 'eager', 'DGEMM emulated (eager)'), ('dgemm', 'performant', 'DGEMM, strategy performant'), ('sgemm', None, 'SGEMM'), ('int8_gemmex', None, 'INT8 GemmEx (G multiply-adds x 2 per s)')):
    for n in (1000, 2000, 4000, 8000, 16000):
        def cell(c):
            r = [d for d in sel(c, 'gemm', kind=kind, n=n) if tag is None or d.get('tag') == tag]
            if not r: return ''
            d = r[-1]
            if d['status'] != 0: return f"status {d['status']}"
            v = d.get('gflops') or d.get('gops'); e = d.get('probe_relerr'); a = d.get('probe_en')
            return f"{v:,.0f}" + (f" (probe {e:.1e})" if kind == 'dgemm' and e is not None and a is not None else '')
        cells = [cell(c) for c in cards]
        if any(cells): row(f'{lab}, {n}', *cells)
# emulated against native by asum
print('\nRelative difference of sum|C| between emulated (eager) and native DGEMM:\n'); head('n', *cards)
for n in (1000, 2000, 4000, 8000, 16000):
    def cell(c):
        a = [d for d in sel(c, 'gemm', kind='dgemm', n=n, tag='native') if 'asum' in d]; b = [d for d in sel(c, 'gemm', kind='dgemm', n=n, tag='eager') if 'asum' in d]
        return f"{abs(a[-1]['asum']-b[-1]['asum'])/a[-1]['asum']:.2e}" if a and b else ''
    cells = [cell(c) for c in cards]
    if any(cells): row(n, *cells)
print('\nHosts:\n')
for card, files in CARDS:
    for fn in files:
        p = os.path.join(HERE, 'raw', fn)
        if os.path.exists(p):
            print(f'- `{fn}`: ' + ' ; '.join(l.strip()[1:] for l in open(p) if l.startswith('#') and not l.startswith('#END') and not l.startswith('#DATE')))
