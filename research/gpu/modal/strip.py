"""Blanks every comment-only line of the Zig and ZON files under a tree, keeping
the line count, so that compiled code and line numbers are unchanged."""
import os, sys
root = sys.argv[1]
for d, _, files in os.walk(root):
    for f in files:
        if not f.endswith(('.zig', '.zon')):
            continue
        p = os.path.join(d, f)
        lines = open(p).read().split('\n')
        out = ['' if l.lstrip().startswith('//') else l for l in lines]
        open(p, 'w').write('\n'.join(out))
