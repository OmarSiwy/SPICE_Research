#!/bin/bash
# On a runner, before a timing: the core's exact factor, and with `layouts` the two small layouts as cases, with `openmp`
# ngspice's OpenMP build. Quiet but for a failure.
set -e
cd "$(dirname "$0")"
export TESTBED_DATA=${TESTBED_DATA:-/home/claude/work/testbed-data}
{
  bash exact/build.sh
  for what in "$@"; do case $what in
    layouts) bash ../iterations/layout_cases.sh digital_pll caravel_clocking ;;
    openmp)
      oracle=/home/claude/work/r4/oracle; source=$(mktemp -d); mkdir "$source/build"
      git clone -q https://github.com/ngspice/ngspice "$source/src"; git -C "$source/src" checkout -q 724dc77
      sudo apt-get install -y -q autoconf automake libtool bison flex
      (cd "$source/src" && ./autogen.sh)
      (cd "$source/build" && ../src/configure --prefix=$oracle/ng-omp --disable-debug --without-x --with-readline=no --enable-klu --disable-xspice --disable-cider --disable-osdi --enable-openmp && make -j4 && make install) ;;
  esac; done
} > /tmp/prepare.log 2>&1 || { tail -40 /tmp/prepare.log; exit 1; }
