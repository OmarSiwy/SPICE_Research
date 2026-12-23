#!/bin/bash
# ESpice build on a Modal CPU sandbox. Args: BRANCH TAG [EXTRA zig build flags...]
# Log tee'd to the volume; Zig caches on local disk, snapshotted to the volume as a tar.
BRANCH=${1:-development}; TAG=${2:-main}; shift 2
V=/vol/gpu2; mkdir -p $V/dl $V/bin $V/logs
LOG=$V/logs/build-$TAG.log
exec >>"$LOG" 2>&1
echo "=== build start $(date -u +%FT%TZ) branch=$BRANCH tag=$TAG extra=$*"
export PATH=/usr/local/cuda/bin:/tmp/zig:$PATH
nproc; free -g | head -2; df -h /tmp | tail -1
which ptxas fatbinary nvcc python3 git curl xz 2>&1
ptxas --version 2>&1 | head -2
ZV='0.18.0-dev.349+d924f83bf'
cd /tmp
if [ ! -x /tmp/zig/zig ]; then
  if [ ! -s $V/dl/zig.tar.xz ]; then
    python3 - <<PY
import urllib.request, urllib.parse, sys
for name in ("zig-x86_64-linux-$ZV.tar.xz", "zig-linux-x86_64-$ZV.tar.xz"):
    url = "https://pkg.machengine.org/zig/" + urllib.parse.quote(name)
    try:
        d = urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "curl/8"}), timeout=120).read()
        open("$V/dl/zig.tar.xz", "wb").write(d); print("zig from", url, len(d)); break
    except Exception as e:
        print("zig fetch failed", url, e)
PY
  fi
  mkdir -p /tmp/zig && tar -xJf $V/dl/zig.tar.xz -C /tmp/zig --strip-components=1
fi
zig version || { echo "FATAL no zig"; exit 3; }
SRC=/tmp/espice-$(echo $BRANCH | tr / _)
if [ ! -d $SRC ]; then
  python3 - <<PY
import urllib.request, tarfile, io, os
url = "https://github.com/Scouren/ESpice/archive/refs/heads/$BRANCH.tar.gz"
d = urllib.request.urlopen(url, timeout=180).read()
t = tarfile.open(fileobj=io.BytesIO(d))
top = t.getnames()[0].split("/")[0]
t.extractall("/tmp/x-$TAG")
os.rename("/tmp/x-$TAG/" + top, "$SRC")
print("espice", top, len(d))
PY
  cd $SRC || { echo "FATAL no source"; exit 4; }
  # Patch 1 (build config): GPU kernels only for the models the decks use.
  grep -n 'gpu_host_only.has(m.name)' build.zig
  sed -i 's|if (!gpu_kernels or gpu_host_only.has(m.name)) continue;|if (!gpu_kernels or !gpu_keep.has(m.name)) continue;|' build.zig
  echo 'const gpu_keep = std.StaticStringMap(void).initComptime(.{ .{"resistor"}, .{"capacitor"}, .{"inductor"}, .{"vsource"}, .{"isource"}, .{"mos1"}, .{"diode"}, .{"bsim4va"}, .{"psp103"} });' >> build.zig
  # Patch 2 (CLI): expose calibrate's existing sys_root option, for containers without /sys/module/nvidia.
  sed -i 's|        if (!std.mem.eql(u8, arg, "--compile-all")) return usageFail();|        if (std.mem.startsWith(u8, arg, "--sys-root=")) {\n            opts.sys_root = arg["--sys-root=".len..];\n            continue;\n        }\n        if (!std.mem.eql(u8, arg, "--compile-all")) return usageFail();|' src/main.zig
  grep -n 'gpu_keep' build.zig | head -3; grep -n 'sys-root' src/main.zig
fi
cd $SRC
# Restore caches from the volume (second attempt resumes).
if [ ! -d /tmp/zc ] && [ -s $V/cache.tar ]; then echo "restoring cache"; tar -xf $V/cache.tar -C /tmp; du -sh /tmp/zc /tmp/zg; fi
snap() { tar -cf $V/cache.tar.new -C /tmp zc zg 2>/dev/null && mv $V/cache.tar.new $V/cache.tar && echo "[snap $(date -u +%T) $(du -sh $V/cache.tar | cut -f1)]"; }
( while sleep 60; do echo "--- $(date -u +%T) load $(cut -d' ' -f1-3 /proc/loadavg) mem $(free -g | awk 'NR==2{print $3"/"$2}') zc $(du -s /tmp/zc 2>/dev/null | cut -f1)"; ps -eo etimes,rss,args --sort=-etimes | grep -E 'zig|ptxas|fatbinary|vera' | grep -v grep | cut -c1-230 | head -24; done ) &
MON=$!
( sleep 600; while true; do snap; sleep 480; done ) &
SNAP=$!
T0=$(date +%s)
export ZIG_LOCAL_CACHE_DIR=/tmp/zc ZIG_GLOBAL_CACHE_DIR=/tmp/zg
zig build exe -Doptimize=ReleaseFast -Dcpu=x86_64_v3 -Dcuda-arch=sm_80 -Dhip-arch=none "$@" -j16 -p $SRC/out-$TAG
RC=$?
echo "=== zig build rc=$RC after $(( $(date +%s) - T0 )) s"
kill $MON $SNAP 2>/dev/null
if [ $RC -eq 0 ] && [ -x $SRC/out-$TAG/bin/espice ]; then
  cp $SRC/out-$TAG/bin/espice $V/bin/espice-$TAG && ls -la $V/bin/ && $V/bin/espice-$TAG --version
  echo "BUILD-OK $TAG"
else
  echo "BUILD-FAILED $TAG rc=$RC"
fi
snap
sync $V 2>/dev/null
echo "=== build end $(date -u +%FT%TZ)"
