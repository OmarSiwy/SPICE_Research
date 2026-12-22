#!/bin/sh
# cg.sh <description> [args]: cachegrind of one 1-worker run (L1 48 KiB/12, L2 2 MiB/16 as LL), nice
cd /home/claude/work/r5/audit-loops; c=$1; shift
nice -n 19 valgrind --tool=cachegrind --cache-sim=yes --D1=49152,12,64 --LL=2097152,16,64 --branch-sim=yes --cachegrind-out-file=cg/$c.out bin/v3p/vs-driver desc/$c /tmp/cg.$c workers=1 repeats=1 "$@" > cg/$c.log 2>&1

