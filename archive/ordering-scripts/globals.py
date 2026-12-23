"""Lists the globals a pickle names, without executing it (pickletools disassembly)."""
import pickletools, sys
for path in sys.argv[1:]:
    names = set()
    ops = list(pickletools.genops(open(path, 'rb')))
    strings = []
    for op, arg, pos in ops:
        if op.name in ('GLOBAL',):
            names.add(arg)
        if op.name in ('SHORT_BINUNICODE', 'BINUNICODE', 'UNICODE'):
            strings.append(arg)
        if op.name == 'STACK_GLOBAL':
            names.add(' '.join(strings[-2:]))
    print(path.split('/')[-1], sorted(names))
