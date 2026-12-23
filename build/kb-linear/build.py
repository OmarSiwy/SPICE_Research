"""Builds ledger rows, verdict files and link-checked topic files for the `linear` writer. Input: d_*.py, t_*.md."""
import re, os, sys, glob, runpy
ROOT = '/home/claude/work/cc-kb/docs/research'
K = {  # key: (path from docs/research, link name)
 'es04':('sources/espice/04-levers-cpu.md','ESpice 04'), 'es07':('sources/espice/07-prior-work.md','ESpice 07'),
 'es09':('sources/espice/09-after-the-levers.md','ESpice 09'), 'es10':('sources/espice/10-device-lu-chain.md','ESpice 10'),
 'es11':('sources/espice/11-lever-gate.md','ESpice 11'), 'es18':('sources/espice/18-lever-verdicts.md','ESpice 18'),
 'r1':('sources/lead/RESEARCH-challengers.md','round 1'), 'r2':('sources/lead/RESEARCH-challengers-v2.md','round 2'),
 'a3':('sources/lead/round3-AUDIT.md','audit 3'), 'a4':('sources/lead/round4-AUDIT.md','audit 4'),
 'brief':('sources/lead/circuit-core-build-prompt.md','brief'), 'plan':('sources/lead/PLAN.md','PLAN'), 'fid':('sources/lead/FIDELITY.md','FIDELITY'),
 'net':('sources/r3/netlists/REPORT.md','r3 netlists'), 'netd':('sources/r3/netlists/DELTA.md','r3 netlists delta'),
 'cf':('sources/r3/crossfield/REPORT.md','r3 crossfield'), 'cfd':('sources/r3/crossfield/DELTA.md','r3 crossfield delta'),
 'src':('sources/r3/sources/REPORT.md','r3 sources'), 'srcd':('sources/r3/sources/DELTA.md','r3 sources delta'),
 'cf2':('sources/r4/crossfield2/REPORT.md','r4 crossfield2'), 'cf2d':('sources/r4/crossfield2/DELTA.md','r4 crossfield2 delta'),
 'big':('sources/r4/bigdesigns/REPORT.md','r4 bigdesigns'), 'bigd':('sources/r4/bigdesigns/DELTA.md','r4 bigdesigns delta'),
 'sol':('sources/r5/solver/REPORT.md','r5 solver'), 'aud':('sources/r5/audit-linear/REPORT.md','r5 audit-linear'),
 'chk':('sources/r5/check/REPORT.md','r5 check'), 'mod':('sources/r5/modal-batch/REPORT.md','r5 modal-batch'),
 'run':('sources/r5/runtime/REPORT.md','r5 runtime'), 'tl':('sources/r5/timeloop/REPORT.md','r5 timeloop'),
 'bott':('../../research/bottlenecks/REPORT.md','bottlenecks'), 'bench':('../BENCH.md','BENCH'), 'dec':('../DECISIONS.md','DECISIONS'),
 'form':('sources/r3/formulations/REPORT.md','r3 formulations'), 'lit':('sources/r3/literature/REPORT.md','r3 literature'),
}
def heads(path):
    out, code, seen = [], False, {}
    for l in open(path):
        if l.startswith('```'): code = not code
        m = None if code else re.match(r'(#+) (.*)', l)
        if m:
            t = m[2].strip(); plain = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', t).replace('`','').replace('**','')
            s = re.sub(r'[^\w\- ]', '', plain.lower()).replace(' ', '-')
            n = seen.get(s, 0); seen[s] = n + 1; out.append((plain, s + (f'-{n}' if n else ''), t))
    return out
H, bad = {}, []
def link(m, up=''):
    parts = m[1].split('|'); key, h = parts[0], parts[1] if len(parts) > 1 else ''
    if key not in K: bad.append(m[0]); return m[0]
    path, name = K[key]; full = os.path.normpath(os.path.join(ROOT, path))
    if key not in H: H[key] = heads(full)
    text = parts[2] if len(parts) > 2 else name
    if not h: return f'[{text}]({up}{path})'
    c = [x for x in H[key] if x[0].startswith(h)]
    if not c: bad.append(m[0]); return m[0]
    if len(parts) <= 2:
        short = re.match(r'(\d+(\.\d+)*|\([a-g]\)|[A-Z]\d+[a-z]?|[A-G])[.\s:]', c[0][0] + ' '); text = name + (' ' + ('§' if short[1][0].isdigit() else '') + short[1] if short else '')
    return f'[{text}]({up}{path}#{c[0][1]})'
def res(s, up=''): return re.sub(r'\[\[([^\]]+)\]\]', lambda m: link(m, up), s)
first = lambda s: re.split(r'(?<=\.)\s(?=[A-Z0-9"`*(])', s.strip(), maxsplit=1)[0].rstrip('.')
items, order, intro = [], [], {}
STAT = {'built','building','planned','hook','pinned only','closed: measured','closed: argued','never tested','owner ruled out'}
def section(file, title, text=''): order.append(file); intro[file] = (title, text)
def I(id, name, status, verdict, factor, best, what, reason, assumed='', lesson='', reopen='', links='', code=''):
    assert status in STAT, (id, status); assert verdict.split(':')[0] in ('TAKEN','DISCARDED','OPEN'), id
    assert id not in [i['id'] for i in items], id
    items.append(dict(id=id, name=name, status=status, verdict=verdict, factor=factor, best=best, what=what, reason=reason, assumed=assumed, lesson=lesson, reopen=reopen, links=links, code=code, file=order[-1]))
for f in sorted(glob.glob('d_*.py')): exec(open(f).read())
clean = lambda s: re.sub(r'\s+', ' ', s).strip()
os.makedirs(ROOT + '/verdicts', exist_ok=True)
for f in dict.fromkeys(order):
    t, x = intro[f]; out = [f'# Verdicts: {t}', '', res(clean(x), '../') if x else '', '']
    for i in (i for i in items if i['file'] == f):
        out += [f"### {i['id']} {i['name']}: {i['verdict']}", '', f"- **What it is.** {clean(i['what'])}", f"- **Reasoning.** {clean(i['reason'])}"]
        for k, l in (('assumed','What it assumed'),('lesson','Lesson'),('reopen','What would improve or reopen it')):
            if i[k]: out.append(f'- **{l}.** {clean(i[k])}')
        out += [f"- **Evidence.** {clean(i['links'])}" + (f". Code: {clean(i['code'])}." if i['code'] else ''), '']
    s = res('\n'.join(out), '../').replace('](ordering-','](../ordering-').replace('](sources/','](../sources/'); open(f'{ROOT}/verdicts/{f}', 'w').write(s)
    print(f, len(s.split()), 'words')
strip = lambda s: re.sub(r'\[\[[^\]]+\]\]', '', clean(s)).replace(' ()','').replace('  ',' ')
rows = ['id\tname\twhat\tstatus\tevidence\tfactor\tbest_number\treopen_or_kill\tsource\tcode_or_plan']
for i in items:
    hs = [h for h in heads(f"{ROOT}/verdicts/{i['file']}") if h[0].startswith(i['id'] + ' ')]; anchor = hs[0][1]
    code = (clean(i['code']) + '; ' if i['code'] else '') + f"[verdict](verdicts/{i['file']}#{anchor})"
    rows.append('\t'.join([i['id'], i['name'], first(strip(i['what'])), i['status'], first(strip(i['reason'])), i['factor'], strip(i['best']), strip(i['reopen']).rstrip('.') or 'none', res(clean(i['links'])), code]))
open(f'{ROOT}/ideas-linear.tsv', 'w').write('\n'.join(rows) + '\n')
for f in glob.glob('t_*.md'):
    s = res(open(f).read()); open(f'{ROOT}/{f[2:]}', 'w').write(s); print(f[2:], len(s.split()), 'words')
from collections import Counter
print(len(items), 'ideas', dict(Counter(i['status'] for i in items)), dict(Counter(i['verdict'] for i in items)))
if bad: print('UNRESOLVED', bad); sys.exit(1)
