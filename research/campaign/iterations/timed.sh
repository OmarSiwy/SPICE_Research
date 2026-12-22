#!/bin/bash
# timed.sh <options of time.py>: the paired timing with the machine's load before and after, and every compiler that ran beside it.
cd "$(dirname "$0")"; : "${TESTBED_DATA:?}"
date; uptime
(while sleep 5; do ps -eo pcpu,args --sort=-pcpu | awk 'NR > 1 && $1 > 20' | grep -vE "ngspice -b|testbed tran|ps -eo" | cut -c1-100; done) > out/beside.txt & watch=$!
python3 cloud/time.py "$@"
kill $watch; date; uptime; echo "beside it, over 20% of a processor: $(sort out/beside.txt | uniq -c | sort -rn | head -5)"
