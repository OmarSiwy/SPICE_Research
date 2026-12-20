#!/bin/sh
# Runs a bench binary K times, each run's TSV and table under a prefix,
# with the load average before each run. Usage: bench_repeat.sh BIN PREFIX K [taskset-cpus]
set -e
bin=$1; prefix=$2; k=$3; cpus=$4
for i in $(seq 1 $k); do
  echo "run $i: $(cat /proc/loadavg)" >> ${prefix}.load
  if [ -n "$cpus" ]; then
    taskset -c $cpus $bin > ${prefix}_$i.tsv 2> ${prefix}_$i.txt
  else
    $bin > ${prefix}_$i.tsv 2> ${prefix}_$i.txt
  fi
done
