#!/bin/bash
# pair.sh <before's vs-driver> <after's> <folder for answers> <turns> <deck.txt>...: in turns on the card, a process each: a first run and two more for the small, one for layout_rw. Under timed.sh.
set -u; before=$1 after=$2 out=$3 turns=$4; shift 4; export CUDA_VISIBLE_DEVICES=0; mkdir -p "$out"
for turn in $(seq "$turns"); do for deck in "$@"; do name=$(basename "$deck" .txt); runs=5; [ "$name" = layout_rw ] && runs=1
  for side in before after; do program=$before; [ $side = after ] && program=$after
    "$program" "$deck" "$out/$name.$side" workers=4 repeats=$runs window=12 evaluate=cuda > "$out/said" 2>&1 || { echo "$name $side FAILED"; tail -2 "$out/said"; }
    echo "$turn $name $side $(grep -E '^(run_ns|steps)' "$out/$name.$side" | tr '\n' ' ') rows $(grep '^row' "$out/$name.$side" | sha256sum | cut -c1-16)"
done; done; done
