#!/usr/bin/env bash
# The paid run's shell half; run.py is the other.
#   run.sh image <out>         no card: builds the driver, with and without the probe, for any AVX2 host, and makes the decks
#   run.sh part <out> <name>   on a card: long | short | control | cpu | regions | wide
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$here/../../../../..; mkdir -p "$2"; out=$(cd "$2" && pwd); cores=$(nproc); [ "$cores" -gt 16 ] && cores=16
drive() { # program, deck, runs, workers, pins; prints the times, the steps and a hash of every row
  "$out/$1/bin/vs-driver" "$out/$2.txt" "$out/answers" workers="$4" repeats="$3" "${@:5}" > "$out/said" 2>&1 || { echo "@ $2 workers=$4 ${*:5} FAILED"; tail -3 "$out/said"; return 1; }
  echo "@ $2 workers=$4 ${*:5} $(grep -E '^(status|run_ns|steps)' "$out/answers" | tr '\n' ' ') rows $(grep -E '^row ' "$out/answers" | sha256sum | cut -c1-16)"
}
case $1 in
image)
  for probe in false true; do (cd "$root" && python3 -m ziglang build vs-driver -Doptimize=ReleaseFast -Dcpu=x86_64_v3 -Dprobe=$probe --prefix "$out/$([ $probe = true ] && echo probed || echo plain)"); done
  for d in "$here"/decks/*.xz; do xz -dc "$d" > "$out/$(basename "$d" .xz)"; done
  python3 -I "$here/../ram128.py" "$out/layout_100k.txt" "$out/layout_rw.txt"
  (cd "$out" && sha256sum -c "$here/decks/sha256sums" && sha256sum */bin/vs-driver) | cut -c1-90; echo "IMAGE ready" ;;
part)
  case $3 in
  long) drive plain layout_rw 2 "$cores" window=12 evaluate=cuda; python3 -I "$here/../ram128.py" read "$out/answers" | tail -1 ;;
  short) for w in 4 "$cores"; do drive plain layout_100k 3 "$w" window=12 evaluate=cuda; done ;;
  control) for d in digital_pll_use caravel_clocking_use logic_10k sram_10k; do drive plain $d 6 4 window=12 evaluate=cuda; done ;;
  cpu) for w in 4 "$cores" 8 1; do drive plain layout_100k 1 "$w"; done ;;
  regions) for d in layout_100k layout_rw; do drive probed $d 1 "$cores" window=12 evaluate=cuda; grep '^region' "$out/answers"; done ;;
  wide) drive plain layout_rw 1 "$cores" window=16 evaluate=cuda; python3 -I "$here/../ram128.py" read "$out/answers" | tail -1 ;;
  *) echo "no part $3"; exit 2 ;;
  esac ;;
*) sed -n '2,5p' "$0"; exit 2 ;;
esac
