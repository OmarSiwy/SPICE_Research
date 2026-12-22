#!/bin/bash
# Everything of this batch that is a time, on a bare Ubuntu machine with real cores (a Modal sandbox): from public sources to
# JSON lines on standard output, each line with its kind. Run from the repository's root.
#   real_cores.sh <what> ...      what: stock, linear, split, layout, stock_layout
set -uo pipefail
export USER=${USER:-$(id -un)}
here=$PWD/research/campaign/matrix; T=$PWD/research/testbed; W=/home/claude/work; D=$W/testbed-data-matrix
say() { sed "s/^/$1 /"; }
{
  bash $T/remote/setup.sh machine && bash $T/remote/setup.sh tools
  mkdir -p $D/{cases,designs,matrices,build}; ln -sfn $W/testbed-data/model $D/model
  layouts="digital_pll caravel_clocking"; [[ " $* " == *layout* ]] && layouts="$layouts mgmt_protect"
  (cd $T && python3 -I sky130.py $W/r4/bigdesigns $layouts && make -s BUILD=$D/testbed-build) && make -s -C $here
  for d in $layouts; do python3 -I $here/designs.py $d && python3 -I $here/settle.py $d; done
  python3 $here/large.py logic_10k
} > /tmp/setup.log 2>&1
for made in $D/testbed-build/testbed $D/build/split $D/cases/logic_10k.ngspice $(for d in $layouts; do echo $D/cases/$d.ngspice; done); do
  [ -s $made ] || { echo "setup failed: no $made"; tail -40 /tmp/setup.log; exit 1; }
done
echo "setup done"
lscpu | grep -E "Model name|^CPU\(s\)|Thread|Core|L2|L3" | say cpu
stop='share=1e-5 relative=1'
for what in "$@"; do case $what in
stock)      # ngspice whole, one thread, each solver; twice, interleaved
  for r in 1 2; do for c in digital_pll caravel_clocking logic_10k; do for s in "" --sparse; do
    timeout 700 taskset -c 1 python3 -I $here/stock.py $c --no-write $s > /tmp/one 2>&1; code=$?; [ $code = 0 ] && tail -1 /tmp/one | say stock || echo "stock $c $s ended with $code (124: over 700 s): $(tail -1 /tmp/one | cut -c1-200)"; done; done; done ;;
linear)
  for c in logic_10k digital_pll caravel_clocking; do RUNS="fronts
Y5c $stop
Y5c
mx-incomplete incomplete=1e-2 $stop
mx-incomplete incomplete=1e-3 $stop
mx-incomplete incomplete=1e-2
es-stale $stop" taskset -c 1 bash $here/linear_time.sh $c 3 | say linear; done ;;
split)
  for c in logic_10k digital_pll; do
    order=$here/orders/$c.metis.order; [ -f $order ] || order=-
    inverse=3e-2; [ $c = logic_10k ] && inverse=1e-1
    $D/testbed-build/testbed tran $c data=$D ideas=Y5c order=${order/#-/amd} $stop dump=$D/$c.dump > /dev/null
    for cut in 0 1e-3 1e-2; do for r in 1 2; do $D/build/split $D/$c.dump $cut 1,2,4,8,16,32 $order $inverse | sed "s/^{/{\"case\": \"$c\", \"cut\": $cut, /" | say split; done; done
  done ;;
layout)
  order=$here/orders/mgmt_protect.metis.order
  RUNS="Y5c $stop
mx-incomplete incomplete=1e-3 $stop
mx-incomplete incomplete=1e-2 $stop
Y5c" taskset -c 1 bash $here/linear_time.sh mgmt_protect 1 | say linear
  $D/testbed-build/testbed tran mgmt_protect data=$D ideas=Y5c order=$order $stop dump=$D/mgmt_protect.dump > /dev/null
  for cut in 1e-3 1e-2; do $D/build/split $D/mgmt_protect.dump $cut 1,2,4,8,16,32 $order | sed "s/^{/{\"case\": \"mgmt_protect\", \"cut\": $cut, /" | say split; done ;;
stock_layout)
  timeout 1500 taskset -c 1 python3 -I $here/stock.py mgmt_protect --end 1e-12 --no-write > /tmp/one 2>&1; code=$?; [ $code = 0 ] && tail -1 /tmp/one | say stock || echo "stock mgmt_protect ended with $code (124: over 1500 s): $(tail -1 /tmp/one | cut -c1-200)" ;;
esac; done
