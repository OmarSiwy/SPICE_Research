#!/usr/bin/env bash
# The paid run's shell half; run.py is the other.
#   run.sh image <out>         no card: builds card-window, main's driver and graph.cu for any AVX2 host, unpacks the decks. NV: NVIDIA's compiler (its wheels, nvidia/cu13); without it nvcc of the path
#   run.sh part <out> <name>   on a card: pll | clocking | logic | sram | cpu | graph | kernels | tune
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$here/../../../../..; out=$2; mkdir -p "$out"
card() { echo "@ $1 lanes=$2 ${*:3}"; "$out/bin/card-window" "$out/$1.txt" on=cuda lanes="$2" workers="${WORKERS:-4}" "${@:3}" 2>&1; }
case $1 in
image)
  (cd "$root" && python3 -m ziglang build card-window vs-driver -Doptimize=ReleaseFast -Dcpu=x86_64_v3 --prefix "$(cd "$out" && pwd)")
  for d in "$here"/decks/*.xz; do xz -dc "$d" > "$out/$(basename "$d" .xz)"; done
  if [ -n "${NV:-}" ]; then nvcc=("$NV/bin/nvcc" "-L$NV/lib"); else nvcc=(nvcc); fi
  "${nvcc[@]}" -O3 -std=c++17 --extended-lambda -gencode arch=compute_80,code=sm_80 -gencode arch=compute_86,code=sm_86 -gencode arch=compute_90,code=sm_90 -o "$out/graph" "$here/../graph.cu"
  (cd "$out" && sha256sum bin/* graph ./*.txt) | cut -c1-16,65-; echo "IMAGE ready" ;;
part)
  case $3 in
  pll) for w in 12 16; do card digital_pll_use $w runs=6 check=1; done ;;
  clocking) for w in 12 16; do card caravel_clocking_use $w runs=6 check=1; done ;;
  logic) for w in 6 12 16; do card logic_10k $w runs=6 check=1; done ;;
  sram) for w in 8 12 16; do card sram_10k $w runs=6 check=1; done ;;
  cpu) for d in digital_pll_use caravel_clocking_use logic_10k sram_10k; do for n in 4 8 16; do [ "$n" -le "$(nproc)" ] || continue
         "$out/bin/vs-driver" "$out/$d.txt" "$out/answers" workers=$n repeats=5 > /dev/null; echo "@ cpu $d workers=$n $(grep '^run_ns' "$out/answers")"; done; done ;;
  graph) "$out/graph" ;;
  kernels) for w in 6 12 16; do card digital_pll_use $w runs=1 kernels=1; done; card logic_10k 6 runs=1 kernels=1 ;;
  tune) for again in 1 2 3; do for d in digital_pll_use caravel_clocking_use; do for how in pieces=64 ahead=1 pieces=32 pieces=16; do card $d 12 runs=3 $how; done; done; done ;;
  *) echo "no part $3"; exit 2 ;;
  esac ;;
*) sed -n '2,5p' "$0"; exit 2 ;;
esac
