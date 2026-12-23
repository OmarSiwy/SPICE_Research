#!/bin/bash
# Card runs 2 and 3. `cards.sh build <out>`: everything that needs no card. `cards.sh run <out>`: on a card, a few minutes.
# NV: the folder of NVIDIA's compiler (its PyPI wheels, nvidia/cu13). Prints PASS or FAIL for each committed line.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); out=$2; mkdir -p "$out"
case $1 in
link)     # needs only NV: the two programs. libcuda.so.1 comes with a card's driver, so the linker gets a stand-in.
  printf 'int cuModuleLoad(){return 1;} int cuModuleGetFunction(){return 1;} int cuLaunchKernel(){return 1;}\n' > "$out/stub.c"
  gcc -shared -fPIC -Wl,-soname,libcuda.so.1 -o "$out/libcuda.so" "$out/stub.c"
  flags="-O3 -std=c++17 --extended-lambda -gencode arch=compute_80,code=sm_80 -gencode arch=compute_90,code=sm_90"
  "$NV/bin/nvcc" $flags -o "$out/loop" "$here/loop.cu" -L"$out" -L"$NV/lib" -lcuda; "$NV/bin/nvcc" $flags -o "$out/solve" "$here/solve.cu" -L"$NV/lib"
  "$NV/bin/nvcc" $flags -o "$out/sweep" "$here/../../paths/kernel/sweep.cu" -L"$NV/lib" ;;
build)
  bash "$0" link "$out"
  [ -f "$out/bsim4.ptx" ] || { bash "$here/build.sh" "$out/model"; cp "$out/model/bsim4.ptx" "$out/"; }
  for m in 80 90; do "$NV/bin/ptxas" --arch=sm_$m -O3 -o "$out/bsim4.sm_$m.cubin" "$out/bsim4.ptx"; done
  data=${TESTBED_DATA:-/home/claude/work/testbed-data}; ideas="ideas=r5w-W,cg-couple,ce-publish by=block strict=1 stop=1e-3 data=$data"
  for w in 16 32 64; do "$data/build/testbed" tran logic_10k $ideas width=$w problem="$out/w$w.problem" waveform="$out/w$w.wave" snapshot="$out/w$w.window" at=10 > "$out/w$w.json"; done
  "$data/build/testbed" tran logic_10k $ideas width=32 zero_bias=1 waveform="$out/same.wave" > "$out/same.json"; ls -la "$out" ;;
run)
  nvidia-smi --query-gpu=name,driver_version,clocks.max.sm,memory.total --format=csv,noheader
  case $(nvidia-smi --query-gpu=name --format=csv,noheader) in *H100*) m=90;; *A100*) m=80;; *) echo "no machine code for this card"; exit 1;; esac
  chmod +x "$out/solve" "$out/loop" "$out/sweep"
  export LOOP_TABLES=$here/logic_10k_cards.f64
  for w in 16 32 64; do echo "== one window solved, width $w"; "$out/solve" "$out/w$w.window" || echo "FAIL: solve exit $?"; done
  for w in 16 32 64; do echo "== the kept polynomial's sweep, width $w"; "$out/sweep" "$out/w$w.window" 1e-3 || echo "FAIL: sweep exit $?"; done
  for w in 16 32 64; do for again in 1 2 3; do echo "== loop, width $w, process $again"; "$out/loop" "$out/w$w.problem" $w "$out/bsim4.sm_$m.cubin" "$out/w$w.wave" || echo "FAIL: loop exit $?"; done; done
  echo "== the same threshold as the loop, width 32: under 1e-9 V expected"; "$out/loop" "$out/w32.problem" 32 "$out/bsim4.sm_$m.cubin" "$out/same.wave" || true ;;
esac
