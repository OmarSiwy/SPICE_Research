#!/bin/bash
# prices.py on one of GitHub's runners (build/remote.sh starts it from research/testbed):
#   ../held/prices.sh collect fit | unseen | long repeats=<n>      what an exact and a held solver take on each circuit, into ../held/logs
#   ../held/prices.sh judge fit | unseen | long repeats=<n> <the whole hash of the commit before> [without=<case>]      the two programs' own choices
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
mode=$1 which=$2 repeats=$3; before=${4:-} without=${5:-without=}
{
  mkdir -p /tmp/decks /tmp/before
  python3 "$here/prices.py" decks /tmp/decks "$which" | tail -1 | tr ' ' '\n' | grep -vx "${without#without=}" | paste -sd' ' > /tmp/names
  export MATRIX_DATA=${TESTBED_DATA:-/home/claude/work/testbed-data}
  for layout in $(tr ' ' '\n' < /tmp/names | grep -E '^(digital_pll|caravel_clocking|gpio_control_block|mgmt_protect)' || true); do
    if bash "$root/research/campaign/iterations/layout_cases.sh" "${layout%%@*}" && (cd "$root/research/campaign/matrix" && python3 -c 'import sys, long_steps; long_steps.deck(sys.argv[1])' $layout); then
      python3 -I "$here/decks.py" /tmp/decks $layout
    else sed -i "s/ $layout\b//" /tmp/names; echo "no $layout"; fi
  done
  trees=$root
  if [ -n "$before" ]; then
    git -C "$root" cat-file -e "$before^{commit}" 2> /dev/null || git -C "$root" fetch -q --depth 1 origin "$before"
    git -C "$root" archive "$before" | tar -x -C /tmp/before
    trees="$root /tmp/before"
  fi
  for tree in $trees; do
    (cd "$tree/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$tree/.zig-cache" -j4 -Drelease -Dprobe --prefix zig-out/release-probe)
  done
} > /tmp/prices.log 2>&1 || { tail -60 /tmp/prices.log; exit 1; }
grep "^no " /tmp/prices.log || true
lscpu | grep -E "Model name|L2|L3"
driver=research/vs-ngspice/zig-out/release-probe/bin/vs-driver
case $mode in
collect) python3 "$here/prices.py" collect "$root/$driver" "$here/logs/collect-$which-$(lscpu | sed -n 's/^Model name: *//p' | tr -c 'A-Za-z0-9\n' '-').json" "$repeats" decks=/tmp/decks $(cat /tmp/names) ;;
judge) python3 "$here/prices.py" judge "$root/$driver" "/tmp/before/$driver" "$repeats" decks=/tmp/decks $(cat /tmp/names) ;;
esac
