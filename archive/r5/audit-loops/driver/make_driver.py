import sys
s=open(sys.argv[1]).read()
a=s.index('\npub fn main(init'); b=s.index('// ---- private ----')
s=s[:a]+open('main.part').read()+s[b:]
i=s.index("/// Every region's calls"); s=s[:i]
s=s.replace('const run = @import("run");','const run = @import("run");\nconst cases = @import("cases");\nconst counting = @import("counting.zig");',1)
s="//! The loops audit's driver: research/vs-ngspice/driver.zig's circuit builder with a counting allocator, page faults and every analysis.\n"+s[s.index('\nconst std'):]
open('driver.zig','w').write(s)
