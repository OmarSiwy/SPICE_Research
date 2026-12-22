#!/bin/bash
# What the timed runs need on a rented machine, from public sources alone, kept in the volume mounted at /keep.
# setup.sh ngspice and setup.sh kernels: once each. setup.sh host: on every machine, for its own processor (2 minutes).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../../../.." && pwd); work=/home/claude/work; keep=/keep
export DEBIAN_FRONTEND=noninteractive
command -v sudo > /dev/null || { printf '#!/bin/bash\nexec env "$@"\n' > /usr/local/bin/sudo; chmod +x /usr/local/bin/sudo; }
case $1 in
ngspice)
  mkdir -p $work/r4/oracle
  oracle=$work/r4/oracle; source=$(mktemp -d); git clone -q https://github.com/ngspice/ngspice "$source/ngspice-src"; git -C "$source/ngspice-src" checkout -q 724dc77
  (cd "$source/ngspice-src" && ./autogen.sh) > /tmp/log 2>&1 || { tail -30 /tmp/log; exit 1; }
  # Stock, and the same with OpenMP, as a user of many cores would build it.
  for kind in ng:--disable-openmp ng-omp:--enable-openmp; do
    b="$source/build-${kind%%:*}"; mkdir "$b"
    (cd "$b" && ../ngspice-src/configure --prefix=$oracle/${kind%%:*} --disable-debug --without-x --with-readline=no --enable-klu --disable-xspice --disable-cider --disable-osdi ${kind##*:} \
       && make -j"$(nproc)" && make install) > /tmp/log 2>&1 || { tail -30 /tmp/log; exit 1; }
    echo "built ${kind%%:*} $(date +%T)"
  done
  mkdir -p $oracle/ngspice-src/src $oracle/ngspice-src/src/maths $oracle/build/src/maths/KLU
  cp -r "$source/ngspice-src/src/include" $oracle/ngspice-src/src/; cp -r "$source/ngspice-src/src/maths/KLU" $oracle/ngspice-src/src/maths/
  cp -r "$source/build-ng/src/include" $oracle/build/src/; cp -r "$source/build-ng/src/maths/KLU/.libs" $oracle/build/src/maths/KLU/
  tar -C $work -cf $keep/oracle.tar r4/oracle; ls -la $keep ;;
kernels)
  source=$(mktemp -d)
  # The straight-line kernels: the core's build has VerA (Scouren/VerA, pinned in its build.zig.zon) write them.
  git clone -q --depth 1 -b vera https://github.com/OmarSiwy/SPICE_Research.git "$source/core"
  (cd "$source/core" && timeout 1500 python3 -m ziglang build check > /tmp/check.log 2>&1) || tail -5 /tmp/check.log      # its tests do not matter here, only what it generates
  echo "checked $(date +%T)"; ls "$source"/core/.zig-cache/o/*/bsim4va.zig | wc -l
  mkdir -p $keep/model/vera
  python3 - "$source/core/.zig-cache" $keep/model <<'P'
import glob, hashlib, re, shutil, sys
kernels = {}
for path in glob.glob(sys.argv[1] + "/o/*/bsim4va.zig"):
    text = open(path).read()
    if "pub fn Kernel(" not in text:
        shutil.copy(path, sys.argv[2] + "/bsim4va.zig")
        continue
    if "unknowns = [_]u8{ 0, 1, 2, 3, }" in text and "currents = [_]u8{ 0, 3, }" in text:
        kernels[hashlib.sha256(text.encode()).hexdigest()] = (int(re.search(r"constant_count = (\d+)", text)[1]), path)
for digest, (constants, path) in sorted(kernels.items(), key=lambda k: k[1]):
    print("kernel", digest[:16], constants, "constants")
folded, flags = sorted(kernels.values())[0], sorted(kernels.values())[-1]
assert folded != flags
shutil.copy(folded[1], sys.argv[2] + "/kernel_folded.zig"); shutil.copy(flags[1], sys.argv[2] + "/kernel_flags.zig")
P
  cp "$source"/core/src/vera/{card,tables}.zig $keep/model/vera/; cp "$source/core/src/vera/abi.zig" $keep/model/
  contract=$(find "$source/core" "$HOME/.cache/zig" -path "*lib/contract.zig" -not -path "*/docs/*" | head -1)
  mkdir -p $keep/model/contract; cp -r "$(dirname "$contract")"/. $keep/model/contract/
  ls -la $keep/model ;;
host)
  mkdir -p $work/build $work/testbed-data/{model,cases} $work/r4
  printf '#!/bin/bash\nexec "$@"\n' > $work/build/count.sh; chmod +x $work/build/count.sh
  tar -C $work -xf $keep/oracle.tar
  cp -r $keep/model/. $work/testbed-data/model/; cp "$repo/research/testbed/model/lib.zig" $work/testbed-data/model/
  cd $work/testbed-data/model
  python3 -m ziglang build-lib -dynamic -OReleaseFast -fstrip -lc --dep contract --dep vera_abi --dep generated --dep kernel_folded --dep kernel_flags -Mroot=lib.zig \
    -Mcontract=contract/contract.zig -Mvera_abi=abi.zig --dep contract -Mgenerated=bsim4va.zig --dep contract -Mkernel_folded=kernel_folded.zig --dep contract -Mkernel_flags=kernel_flags.zig --cache-dir cache -femit-bin=libmodel.so
  ln -sf libmodel.so libroot.so
  [ ! -d $keep/cases ] || cp $keep/cases/* $work/testbed-data/cases/
  make -s -j"$(nproc)" -C "$repo/research/testbed"
  t="$repo/research/testbed"; b=$work/testbed-data/build
  g++ -std=c++17 -O3 -march=native -I"$t/engine" -o $b/kernel_time "$here/../kernel_time.cpp" $b/{circuit,device}.o $work/testbed-data/model/libmodel.so -Wl,-rpath,$work/testbed-data/model ;;
esac
