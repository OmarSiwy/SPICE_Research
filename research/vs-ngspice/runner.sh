#!/bin/bash
# The comparisons of this folder on one of GitHub's runners (build/remote.sh starts it from research/testbed, whose
# setup.sh has made ngspice's serial build): what is missing is built here from public sources, then the command runs.
#   runner.sh against <VerA commit> <package hash> [against.py's arguments]
#        the tree as it is against the same tree on another VerA
#   runner.sh fastest [fastest.py's arguments]
#        ngspice with OpenMP too, and both with -O3 -march=native where builds= names them. A runner is a shared machine
#        of unknown load: its times are indicative, and only side by side
#   runner.sh workers [workers.py's arguments]
#        one worker, two, and the run's own trial of them, on two real cores
#   runner.sh instructions <commit> [name=value ...] <case>...
#        the instructions of one worker's run, the tree of <commit> (40 digits) against this one
#   runner.sh tenth [part=10] <layout>...
#        the accuracy of a layout in use over the first tenth of its run
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
oracle=/home/claude/work/r4/oracle

# driver <tree> <prefix> [build options]: the release driver of a tree.
driver() {
  (cd "$1/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$1/.zig-cache" -j4 -Drelease --prefix "$2" "${@:3}") > /tmp/build.log 2>&1 || { tail -40 /tmp/build.log; exit 1; }
}

# ngspice <folder> <configure flags> <compiler flags>: 45.2 with the flags of setup.sh but for these. Empty compiler flags
# are left unset: set but empty, ngspice is built without any optimisation (it was, once: logs/fastest-ff762ae).
ngspice() {
  [ ! -x "$oracle/$1/bin/ngspice" ] || return 0
  [ -d /tmp/ng/src ] || { git clone -q https://github.com/ngspice/ngspice /tmp/ng/src; git -C /tmp/ng/src checkout -q 724dc77; (cd /tmp/ng/src && ./autogen.sh > /dev/null 2>&1); }
  mkdir -p "/tmp/ng/$1"
  (cd "/tmp/ng/$1" && env ${3:+CFLAGS="$3"} ../src/configure --prefix="$oracle/$1" --disable-debug --without-x --with-readline=no --enable-klu \
     --disable-xspice --disable-cider --disable-osdi "$2" && make -j4 && make install && grep -hE '^CFLAGS = ' Makefile > "$oracle/$1/flags" && grep -q -- ' -O[23]' "$oracle/$1/flags") > /tmp/ng.log 2>&1 || { tail -40 /tmp/ng.log; exit 1; }
}

# layouts <the command's words>: the layouts' decks, settled starts and fine tables, and the two in use, when one is named.
layouts() {
  case " $* " in *digital_pll*|*caravel_clocking*)
    { bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking && bash "$root/research/campaign/matrix/in_use_cases.sh"; } > /tmp/layouts.log 2>&1 || { tail -40 /tmp/layouts.log; exit 1; } ;;
  esac
}

what=$1; shift
lscpu | grep -E "Model name|^CPU\(s\)|Thread|L2|L3"
case $what in
against)
  commit=$1 hash=$2; shift 2
  mkdir /tmp/before; git -C "$root" archive HEAD | tar -x -C /tmp/before
  sed -i -E "s|(VerA#)[0-9a-f]{40}|\1$commit|; s|\"vera-[0-9][^\"]*\"|\"$hash\"|" /tmp/before/build.zig.zon
  grep -A3 "\.vera = " /tmp/before/build.zig.zon
  driver /tmp/before /tmp/before/made; driver "$root" /tmp/after
  sha256sum /tmp/before/made/bin/vs-driver /tmp/after/bin/vs-driver
  python3 -I "$here/against.py" /tmp/before/made/bin/vs-driver /tmp/after/bin/vs-driver "$@" ;;
fastest)
  sudo apt-get install -y -q autoconf automake libtool bison flex > /dev/null
  # The build of ../campaign/combined/prepare.sh, as setup.sh's serial one: CFLAGS not set, so ngspice's own -O2 -s.
  ngspice ng-omp --enable-openmp ""
  case " $* " in *native*) ngspice ng-native --disable-openmp "-O3 -march=native"; ngspice ng-omp-native --enable-openmp "-O3 -march=native" ;; esac
  driver "$root" "$here/zig-out/release"
  (cd "$here" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Drelease -Dprobe=true --prefix zig-out/release-probe) > /tmp/build.log 2>&1 || { tail -40 /tmp/build.log; exit 1; }
  layouts "$@"
  for build in ng ng-omp ng-native ng-omp-native; do
    [ ! -x "$oracle/$build/bin/ngspice" ] || echo "$build: $(cat "$oracle/$build/flags" 2> /dev/null || grep -hE '^CFLAGS = ' "$oracle/build/Makefile" 2> /dev/null || echo "setup.sh's, CFLAGS unset: ngspice's own -O2")"
  done
  python3 -I "$here/fastest.py" run logs=logs/fastest "$@"
  python3 -I "$here/fastest.py" table logs=logs/fastest ;;
instructions)
  commit=$1; shift
  sudo apt-get update -q > /dev/null; sudo apt-get install -y -q valgrind > /dev/null
  git -C "$root" cat-file -e "$commit" 2> /dev/null || git -C "$root" fetch -q --depth 1 origin "$commit"
  mkdir /tmp/before; git -C "$root" archive "$commit" | tar -x -C /tmp/before
  # valgrind knows no AVX-512, and one target makes the counts the same on every runner.
  driver /tmp/before /tmp/before/made -Dcpu=x86_64_v3; driver "$root" /tmp/after -Dcpu=x86_64_v3
  python3 -I "$here/instructions.py" /tmp/before/made/bin/vs-driver /tmp/after/bin/vs-driver "$@" ;;
workers)
  driver "$root" "$here/zig-out/release"; layouts "$@"
  python3 -I "$here/workers.py" "$@" ;;
tenth)
  driver "$root" "$here/zig-out/release"
  layouts "$@"
  python3 -I "$here/tenth.py" "$@" ;;
*) sed -n '2,16p' "$0"; exit 2 ;;
esac
