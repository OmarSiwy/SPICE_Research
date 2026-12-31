#!/bin/bash
# The whole measurement on one Modal CPU container, after the bootstrap in
# launch.py has checked and unpacked the archive into /work/core: the host
# recorded; the core's drivers (-Drelease, ReleaseFast for this CPU), the
# calibration program and the pool probe built from the archive, and stock
# ngspice 45.2 built twice from its own repository at the round-4 commit
# (OpenMP on, its default; and --disable-openmp); the physical cores found;
# the pool probe, the calibration and the comparison run pinned to them.
# Every result goes to the volume under out/<run>/, binaries under
# bin/<tag>-<cpu fingerprint>/.
#
# Args: TAG RUN COMMIT [PHASE...]: TAG names the archive (src/<tag>) and the
# binaries (bin/<tag>), RUN the results (out/<run>); phases: host build
# restore prepare siblings pool calibrate machine measure (default: host
# prepare siblings pool calibrate measure; prepare restores the binaries
# built earlier on the same processor, bin/<tag>-<cpu fingerprint>, or
# builds them; host comes first, as it names that directory; machine builds
# the drivers again on this host's calibrated machine file and measures
# with those), and probe (the host's sibling CPUs and
# the downloads, without the archive: a first look at a host).
# Environment: CASES (default every case), COUNTS (default 1,2,4,8,16,32),
# RUNS (default 5), BUDGET (seconds from the start after which no new run
# begins, default 2150).
set -u
TAG=$1; RUN=$2; COMMIT=$3; shift 3
PHASES=${*:-host prepare siblings pool calibrate measure}
V=/vol; W=/work; CORE=$W/core
OUT=$V/out/$RUN
BIN=""  # bin/<tag>-<cpu fingerprint>, named by the host phase
NGSPICE_COMMIT=724dc77b9153dc75eaec474b1f7a44f1fcf5f362
ESPICE_COMMIT=9578555f68b1af9cdc252113beffdc5f3ae55d4e
CASES=${CASES:-op_chain_100 op_chain_1k op_chain_10k tran_chain_100 tran_chain_1k tran_chain_10k tran_post_200 tran_post_2k dc_sweep_64 dc_sweep_1024 ac_cs_1001 ac_amp_100 op_mesh_1k}
COUNTS=${COUNTS:-1,2,4,8,16,32}
RUNS=${RUNS:-5}
START=$(date +%s)
DEADLINE=$((START + ${BUDGET:-2150}))
mkdir -p "$OUT"
exec >>"$OUT/remote.log" 2>&1
export ZIG_GLOBAL_CACHE_DIR=$W/zg
JOBS=$(nproc)
stamp() { echo "=== $1 $(date -u +%FT%TZ) after $(( $(date +%s) - START )) s"; sync "$V" 2>/dev/null; }
zig() { python3 -m ziglang "$@"; }

host() {
    {
        date -u +%FT%TZ; uname -a; echo "nproc $(nproc)"
        echo "cgroup cpu.max $(cat /sys/fs/cgroup/cpu.max 2>/dev/null)"
        lscpu; lscpu -e
        grep -m1 '^flags' /proc/cpuinfo
        grep -m1 'MHz' /proc/cpuinfo
        free -m
        for c in /sys/devices/system/cpu/cpu[0-9]*; do
            echo "$(basename "$c") siblings=$(cat "$c/topology/thread_siblings_list" 2>/dev/null) core=$(cat "$c/topology/core_id" 2>/dev/null) package=$(cat "$c/topology/physical_package_id" 2>/dev/null)"
        done
        gcc --version | head -1; zig version
    } >"$OUT/host.txt" 2>&1
    echo "avx512: $(grep -o 'avx512[a-z_0-9]*' /proc/cpuinfo | sort -u | tr '\n' ' ')"
    grep -E -m4 '^(vendor_id|cpu family|model|model name|stepping)\s' /proc/cpuinfo | sort -u >"$OUT/cpu.txt"
    grep -m1 '^flags' /proc/cpuinfo >>"$OUT/cpu.txt"
    sha256sum <"$OUT/cpu.txt" | cut -c1-16 >"$OUT/cpu.fingerprint"
    echo "cpu fingerprint $(cat "$OUT/cpu.fingerprint")"
    BIN=$V/bin/$TAG-$(cat "$OUT/cpu.fingerprint"); mkdir -p "$BIN"; echo "binaries in $BIN"
}

models() {
    # The four production models of -Dmodels=default, identical to ESpice main
    # 9578555's (docs/PROVENANCE.md): taken from the archive when it carries
    # them, otherwise from that commit on GitHub; either way checked here.
    local sum model
    cd "$CORE"
    while read -r sum model; do
        mkdir -p "$(dirname "$model")"
        [ -f "$model" ] || curl -sfL --retry 2 "https://raw.githubusercontent.com/Scouren/espice/$ESPICE_COMMIT/$model" -o "$model"
        echo "$sum  $model" | sha256sum -c - || return 1
    done <research/multicore/models.sha256
}

ngspice() {
    # Stock ngspice 45.2, the commit round 4 built (its working tree carries a
    # timing patch, so the source is fetched clean from upstream and its hash
    # checked), configured as round 4 did except for OpenMP.
    set -e
    rm -rf "$W/ng" && mkdir -p "$W/ng" && cd "$W/ng"
    git init -q src && cd src
    git remote add origin https://github.com/ngspice/ngspice
    git fetch -q --depth 1 origin "$NGSPICE_COMMIT" && git checkout -q FETCH_HEAD
    [ "$(git rev-parse HEAD)" = "$NGSPICE_COMMIT" ]
    ./autogen.sh >../autogen.log 2>&1
    local pids=""
    for flavor in omp serial; do
        extra=""; [ $flavor = serial ] && extra=--disable-openmp
        mkdir -p "../build-$flavor"
        (cd "../build-$flavor" && ../src/configure --prefix=/opt/ngspice-$flavor --disable-debug --without-x \
            --with-readline=no --enable-klu --disable-xspice --disable-cider --disable-osdi $extra \
            && make -j"$JOBS" && make install) >"../$flavor.log" 2>&1 &
        pids="$pids $!"
    done
    for pid in $pids; do wait "$pid" || return 1; done
    for flavor in omp serial; do
        echo "$flavor: $(grep -E 'configure .*--prefix' ../build-$flavor/config.log | head -1 | sed 's/^ *//')"
        echo "$flavor USE_OMP: $(grep -h 'define USE_OMP' ../build-$flavor/src/include/ngspice/config.h || echo none)"
        echo "$flavor libgomp: $(ldd /opt/ngspice-$flavor/bin/ngspice | grep -c gomp)"
        tar -C /opt -czf "$BIN/ngspice-$flavor.tgz" "ngspice-$flavor"
    done
}

tree() {
    # What a build of the archive needs besides it: the registry's empty
    # directories (the build globs them) and the packages, fetched once.
    set -e
    cd "$CORE"
    mkdir -p tests/registry/techniques tests/registry/analyses tests/registry/technique_missing \
        tests/registry/analysis_wrong tests/registry/analysis_signature tests/registry/analysis_unlinked \
        tests/registry/case_missing tests/registry/case_signature
    zig build --fetch
    [ -e research/vs-ngspice/zig-pkg ] || ln -s ../../zig-pkg research/vs-ngspice/zig-pkg
}

core_build() {
    set -e
    tree
    cd "$CORE/research/vs-ngspice"
    local pids=""
    zig build --cache-dir ../../.zig-cache -j"$JOBS" -Drelease --prefix zig-out/release >"$OUT/build-release.log" 2>&1 &
    pids="$pids $!"
    zig build --cache-dir ../../.zig-cache -j"$JOBS" -Drelease -Dprobe=true --prefix zig-out/release-probe >"$OUT/build-probe.log" 2>&1 &
    pids="$pids $!"
    (cd "$CORE" && zig build -j"$JOBS" -Drelease calibrate -- size=quick commit="$COMMIT" out="$OUT/machine-quick.zon") >"$OUT/build-calibrate.log" 2>&1 &
    pids="$pids $!"
    for pid in $pids; do wait "$pid" || return 1; done
    cp zig-out/release/bin/vs-driver "$BIN/vs-driver-release"
    cp zig-out/release-probe/bin/vs-driver "$BIN/vs-driver-release-probe"
    cp "$CORE/zig-out/bin/circuit-core-calibrate" "$BIN/"
    mkdir -p "$W/pp" && cp "$CORE/src/base/exec/pool.zig" "$CORE/research/multicore/pool_probe.zig" "$W/pp/"
    (cd "$W/pp" && zig build-exe -OReleaseFast -mcpu=native -Mroot=pool_probe.zig -femit-bin="$BIN/pool-probe")
    gcc -O2 -fno-tree-vectorize -pthread "$CORE/research/multicore/siblings.c" -o "$BIN/siblings"
}

build() {
    models || { echo "FATAL models"; return 1; }
    (ngspice) >"$OUT/build-ngspice.log" 2>&1 &
    local ng=$!
    (core_build) || { echo "FATAL core build"; tail -30 "$OUT"/build-*.log; return 1; }
    wait $ng || { echo "FATAL ngspice build"; tail -40 "$OUT/build-ngspice.log" "$W"/ng/*.log; return 1; }
    cat "$OUT/build-ngspice.log"
    cp "$OUT/cpu.fingerprint" "$BIN/cpu.fingerprint"
    (cd "$BIN" && sha256sum vs-driver-release vs-driver-release-probe circuit-core-calibrate pool-probe siblings ngspice-*.tgz) | tee "$BIN/SHA256SUMS"
}

restore() {
    # A later container measures with an earlier one's binaries only on the
    # same processor (the drivers are built for the build host's CPU): the
    # binaries live under bin/<tag>-<cpu fingerprint>.
    [ -f "$BIN/SHA256SUMS" ] && (cd "$BIN" && sha256sum -c --quiet SHA256SUMS) || { echo "FATAL no binaries for this CPU"; return 1; }
    for flavor in omp serial; do [ -x /opt/ngspice-$flavor/bin/ngspice ] || tar -C /opt -xzf "$BIN/ngspice-$flavor.tgz"; done
}

links() {
    mkdir -p "$W/bin"
    cp "$BIN"/vs-driver-release "$BIN"/vs-driver-release-probe "$BIN"/circuit-core-calibrate "$BIN"/pool-probe "$BIN"/siblings "$W/bin/"
    ln -sf /opt/ngspice-omp/bin/ngspice "$W/bin/ngspice-omp"
    ln -sf /opt/ngspice-serial/bin/ngspice "$W/bin/ngspice-serial"
}

machine() {
    # The planner prices every run against the machine file compiled into the
    # driver, bench/bottleneck/machine.zon: the 2-vCPU bench host's in the archive.
    # Here the drivers are built again on this host's calibrated file (this
    # run's, else the one kept for this CPU), as driver.zig intends ("on this
    # host's machine file"), and they replace the archive-file drivers.
    # Run as `(machine) || exit 7`, where bash ignores `set -e`: every step
    # that can fail says so itself.
    local measured="$OUT/machine.zon"
    [ -s "$measured" ] || measured="$BIN/machine.zon"
    [ -s "$measured" ] || { echo "FATAL no machine file for this CPU"; return 1; }
    [ "$measured" = "$BIN/machine.zon" ] || cp "$measured" "$BIN/machine.zon" || return 1
    if [ ! -x "$BIN/vs-driver-host-release-probe" ] || ! cmp -s "$measured" "$BIN/machine-built.zon"; then
        models || return 1
        tree || return 1
        cp "$measured" "$CORE/bench/bottleneck/machine.zon" || return 1
        cmp "$measured" "$CORE/bench/bottleneck/machine.zon" || return 1
        cd "$CORE/research/vs-ngspice"
        local pids=""
        zig build --cache-dir ../../.zig-cache -j"$JOBS" -Drelease --prefix zig-out/host-release >"$OUT/build-host-release.log" 2>&1 &
        pids="$pids $!"
        zig build --cache-dir ../../.zig-cache -j"$JOBS" -Drelease -Dprobe=true --prefix zig-out/host-release-probe >"$OUT/build-host-probe.log" 2>&1 &
        pids="$pids $!"
        for pid in $pids; do wait "$pid" || { tail -30 "$OUT"/build-host-*.log; return 1; }; done
        cp zig-out/host-release/bin/vs-driver "$BIN/vs-driver-host-release" || return 1
        cp zig-out/host-release-probe/bin/vs-driver "$BIN/vs-driver-host-release-probe" || return 1
        cp "$measured" "$BIN/machine-built.zon" || return 1
        (cd "$BIN" && sha256sum vs-driver-host-release vs-driver-host-release-probe machine-built.zon) | tee "$BIN/SHA256SUMS.host"
    fi
    cp "$BIN/vs-driver-host-release" "$W/bin/vs-driver-release" || return 1
    cp "$BIN/vs-driver-host-release-probe" "$W/bin/vs-driver-release-probe" || return 1
    echo "drivers: built on $measured ($(sha256sum <"$measured" | cut -c1-16))"
}

siblings() {
    taskset -c 0-$(( $(nproc) - 1 )) "$W/bin/siblings" >"$OUT/siblings.tsv"
    python3 -I "$CORE/research/multicore/cores.py" "$OUT/siblings.tsv" "$OUT/cores.txt"
}

probe() {
    mkdir -p "$W/bin" "$CORE/models"
    gcc -O2 -fno-tree-vectorize -pthread "$CORE/research/multicore/siblings.c" -o "$W/bin/siblings"
    siblings
    models && echo "models: fetched from ESpice on GitHub, sha256 checked"
    git ls-remote https://github.com/ngspice/ngspice HEAD
}

first() { head -n "$1" "$OUT/cores.txt" | paste -sd, -; }

pool() {
    local n; n=$(wc -l <"$OUT/cores.txt")
    : >"$OUT/pool.tsv"
    for k in 1 2 4 8 16 32; do
        [ "$k" -le "$n" ] || continue
        taskset -c "$(first "$k")" "$W/bin/pool-probe" "$k" | { [ "$k" -eq 1 ] && cat || tail -n +2; } >>"$OUT/pool.tsv"
    done
    cat "$OUT/pool.tsv"
}

calibrate() {
    local n; n=$(wc -l <"$OUT/cores.txt")
    timeout -k 5 600 taskset -c "$(first "$n")" "$W/bin/circuit-core-calibrate" commit="$COMMIT" out="$OUT/machine.zon" >"$OUT/calibrate.txt" 2>&1
    echo "calibrate rc=$?"
}

measure() {
    cd "$CORE"
    python3 -I research/multicore/measure.py out="$OUT/cases" cores="$OUT/cores.txt" bin="$W/bin" \
        counts="$COUNTS" runs="$RUNS" deadline="$DEADLINE" $CASES
}

stamp "start tag=$TAG run=$RUN commit=$COMMIT phases=[$PHASES] cpus=$(nproc)"
for phase in $PHASES; do
    case $phase in
        host) host ;;
        build) build || exit 5; links ;;
        probe) probe ;;
        restore) restore || exit 6; links ;;
        prepare) if [ -f "$BIN/SHA256SUMS" ]; then restore || exit 6; else build || exit 5; fi; links ;;
        siblings) siblings ;;
        pool) pool ;;
        calibrate) calibrate ;;
        machine) (machine) || exit 7 ;;
        measure) measure ;;
        *) echo "FATAL no phase $phase"; exit 2 ;;
    esac
    stamp "after $phase"
done
stamp "end"
