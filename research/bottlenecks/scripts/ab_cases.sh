#!/bin/sh
# Interleaved A/B runs of bench binaries on chosen cases: for each round and
# each "label=binary" pair, runs the binary with ARGS and keeps its TSV and
# table under PREFIX_<label>_<round>, with the load before each run.
# Usage: ab_cases.sh PREFIX ROUNDS "ARGS" label=binary...
prefix=$1; rounds=$2; args=$3; shift 3
for round in $(seq 1 $rounds); do
  for pair in "$@"; do
    label=${pair%%=*}; bin=${pair#*=}
    echo "$label $round $(cut -d' ' -f1-3 /proc/loadavg)" >> ${prefix}.load
    $bin $args > ${prefix}_${label}_$round.tsv 2> ${prefix}_${label}_$round.txt
  done
done
