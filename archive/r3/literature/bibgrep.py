import re, sys
files = sys.argv[1:]
want = [("Hachtel","tableau"),("Ward","charge"),("Pantelides","consistent"),("Mattsson","dummy"),("Tarjan","depth"),
 ("Gear","simultaneous"),("Brayton","backward"),("Director","adjoint"),("Rohrer","noise"),("Hocevar","sensitivity"),
 ("Nakhla","harmonic"),("Aprille","steady"),("Kundert","RF simulation"),("Hajimiri","phase noise"),("Lelarasmee","waveform"),
 ("Newton","relaxation-based"),("Rabbat","multilevel"),("Weng","exponential"),("Pillage","asymptotic"),("Feldmann","Lanczos"),
 ("Odabasioglu","PRIMA"),("Rewie","trajectory"),("Gustavsen","vector fitting"),("Pelgrom","matching"),("Nagel","SPICE2"),
 ("Melville","homotopy"),("Katzenelson","resistor"),("Fettweis","wave digital"),("Schutt","latency"),("Chua","computer-aided"),
 ("Vlach","computer methods"),("Najm","circuit simulation"),("Kundert","designer"),("Kundert","steady-state methods"),
 ("Pillage","electronic circuit and system"),("Ho","modified nodal"),("Kundert","sparse matrix"),("Middlebrook","loop gain"),
 ("Hui","transmission"),("Johns","scattering"),("Borin","delay-free"),("Yeh","audio"),("Kuthe","VerilogAE"),("Schaft","port-Hamiltonian"),
 ("nther","CAD-based"),("Chen","GPU-accelerated sparse LU"),("Iwata","tractability")]
for f in files:
    txt = open(f, encoding="utf-8", errors="replace").read()
    ents = re.split(r'\n(?=@)', txt)
    for a, k in want:
        for e in ents:
            m = re.search(r'author\s*=\s*[{"](.*?)[}"],?\s*\n', e, re.S|re.I)
            t = re.search(r'title\s*=\s*[{"]+(.*?)[}"]+,?\s*\n', e, re.S|re.I)
            if not m or not t: continue
            if a.lower() in m.group(1).lower() and k.lower() in t.group(1).lower():
                def g(fld):
                    x = re.search(r'\b'+fld+r'\s*=\s*[{"]*([^,}"\n]*)', e, re.I); return x.group(1).strip() if x else ''
                print(f"{f.split('/')[-1][:8]} | {a} | {t.group(1)[:70]!r} | {g('journal') or g('publisher') or g('booktitle') or g('institution')} | v{g('volume')} n{g('number')} p{g('pages')} y{g('year')}")
                break
