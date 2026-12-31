#!/bin/bash
# by.sh <program> <deck> <workers> <out>: MB from memory by function (user space, by the counters r0843, r085a and rff72, 64 bytes each); beside other work on the machine the solver's share moves, ours does not
P=/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf
$P record -o $4.perf -c 20011 -e r0843:u,r085a:u,rff72:u "$1" "$2" "$4.ans" workers=$3 repeats=1 > $4.out 2> $4.err
$P script -i $4.perf -F ip,sym 2>/dev/null | awk '{$1=""; n[$0]++; s++} END{for(k in n) printf "%9.0f MB %5.1f%% %s\n", n[k]*20011*64/1e6, 100*n[k]/s, k}' | sort -rn > $4.by
rm -f $4.perf; head -45 $4.by
