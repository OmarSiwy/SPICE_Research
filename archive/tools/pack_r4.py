"""Stage round-4 research for delivery: reports, scripts and small logs only, workspace paths cleaned."""
import os, re, shutil, sys
SRC = "/home/claude/work/r4"
DST = "/home/claude/work/out/round4"
LANES = ["models", "oracle", "bigdesigns", "dynamics", "crossfield2", "references", "hardware2", "gpu", "gpu2", "audit"]
SKIP_DIRS = {"ext", "build", "ngspice-src", ".zig-cache", "zig-out", "nv", "conformance", "__pycache__", ".git",
             "vera", "vera-src", "espice", "zig-cache", "node_modules", "ng-instr", "cache", "caches"}
TEXT = {".md", ".py", ".zig", ".sh", ".json", ".txt", ".log", ".patch", ".cu", ".tsv", ".csv", ".zon", ".cir", ".sp", ".ptx", ".c", ".h"}
LIMIT = 250_000
PATHS = [("/home/claude/work/r4/", "round4/"), ("/home/claude/work/r3/", "round3/"), ("/home/claude/work/out/", ""),
         ("/home/claude/work/", "work/"), ("/home/claude/scouren/", "repos/"), ("/home/claude/omarsiwy/", "repos/"),
         ("/home/claude/src/research/", "research/"), ("/home/claude/", "~/")]
def main():
    if os.path.isdir(DST): shutil.rmtree(DST)
    kept = skipped = 0
    for lane in LANES:
        root = os.path.join(SRC, lane)
        if not os.path.isdir(root): continue
        for d, dirs, files in os.walk(root):
            dirs[:] = [x for x in dirs if x not in SKIP_DIRS and not x.startswith("bin_")]
            for f in files:
                p = os.path.join(d, f); ext = os.path.splitext(f)[1].lower()
                if os.path.islink(p) or ext not in TEXT or os.path.getsize(p) > LIMIT: skipped += 1; continue
                q = os.path.join(DST, os.path.relpath(p, SRC)); os.makedirs(os.path.dirname(q), exist_ok=True)
                try:
                    t = open(p, encoding="utf-8").read()
                except Exception:
                    skipped += 1; continue
                for a, b in PATHS: t = t.replace(a, b)
                open(q, "w", encoding="utf-8").write(t); kept += 1
    print("kept", kept, "skipped", skipped)
main()
