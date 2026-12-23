#!/bin/bash
# The first card run's shell half; first_run.py is the other. NV: the folder of NVIDIA's compiler (its PyPI wheels, nvidia/cu13).
#   first.sh image <out>          no card: compiles all five programs for both cards, unpacks the data, makes the model's machine code
#   first.sh host <out> <image>   no card: the same sources built for the processor in <out>, on the data unpacked in <image>: a check
#   first.sh part <out> <name>    on a card: barrier | pll | clocking | solve | sweep | anchor | loop
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); out=$2; mkdir -p "$out"; kernel=$here/../kernel; paths=$here/../../paths/kernel
case $1 in
image)
  printf 'int cuModuleLoad(){return 1;} int cuModuleGetFunction(){return 1;} int cuLaunchKernel(){return 1;}\n' > "$out/stub.c"   # libcuda comes with a card's driver
  gcc -shared -fPIC -Wl,-soname,libcuda.so.1 -o "$out/libcuda.so" "$out/stub.c"
  flags="-O3 -std=c++17 --extended-lambda -gencode arch=compute_80,code=sm_80 -gencode arch=compute_90,code=sm_90"
  for p in "$here/barrier" "$here/layout" "$kernel/solve" "$paths/sweep"; do "$NV/bin/nvcc" $flags -o "$out/$(basename "$p")" "$p.cu" -L"$NV/lib"; done
  "$NV/bin/nvcc" $flags -o "$out/loop" "$kernel/loop.cu" -L"$out" -L"$NV/lib" -lcuda
  python3 "$here/pack.py" open "$out"
  for m in 80 90; do "$NV/bin/ptxas" -arch=sm_$m -O3 -o "$out/bsim4.sm_$m.cubin" "$out/bsim4.ptx"; done
  rm -f "$out/libcuda.so" "$out/stub.c"; (cd "$out" && sha256sum *) | cut -c1-16,65-; echo "IMAGE ready" ;;
host)
  for p in "$here/barrier" "$here/layout" "$kernel/solve" "$paths/sweep"; do g++ -O2 -std=c++17 -pthread -x c++ -o "$out/$(basename "$p").host" "$p.cu"; done
  "$out/barrier.host"; for c in digital_pll_use caravel_clocking_use; do echo "window of $c"; "$out/layout.host" "$3/$c.window"; done; "$out/solve.host" "$3/logic_10k.window"; "$out/sweep.host" "$3/logic_10k.window" 1e-3 2 ;;
part)
  case $3 in
  barrier) "$out/barrier" ;;
  pll) "$out/layout" "$out/digital_pll_use.window" ;;
  clocking) "$out/layout" "$out/caravel_clocking_use.window" ;;
  solve) "$out/solve" "$out/logic_10k.window" ;;
  sweep) "$out/sweep" "$out/logic_10k.window" 1e-3 ;;
  anchor) python3 "$here/anchor.py" "$out" ;;
  loop)
    case $(nvidia-smi --query-gpu=name --format=csv,noheader) in *H100*) m=90 ;; *) m=80 ;; esac
    for again in 1 2 3; do LOOP_TABLES=$kernel/logic_10k_cards.f64 "$out/loop" "$out/logic_10k.problem" 32 "$out/bsim4.sm_$m.cubin" "$out/logic_10k.wave"; done ;;
  *) echo "no part $3"; exit 2 ;;
  esac ;;
*) sed -n '2,6p' "$0"; exit 2 ;;
esac
