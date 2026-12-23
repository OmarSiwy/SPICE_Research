#!/bin/bash
# run.sh <case> <tag> [ENV=val ...]: one run of the patched ngspice; waveforms in out/<case>.<tag>.txt, log in out/<case>.<tag>.log
E=/home/claude/work/r5/timeloop/exp; mkdir -p $E/out; c=$1; t=$2; shift 2
sed "s|@OUT@|$E/out/$c.$t.txt|" $E/decks/$c.cir > $E/out/$c.$t.cir
env "$@" nice $E/bin/ngspice-tl -b $E/out/$c.$t.cir > $E/out/$c.$t.log 2>&1; rm $E/out/$c.$t.cir
grep -E "^TL|Accepted|Rejected|Total iter|Transient iter|gmin|source step" $E/out/$c.$t.log | tr '\n' ' '; echo
