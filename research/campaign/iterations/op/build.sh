#!/bin/bash
# Builds op.cpp beside this batch's data.
set -e
NG=/home/claude/work/r4/oracle; here=$(cd "$(dirname "$0")" && pwd); out=${TESTBED_DATA:?}/build
g++ -std=c++17 -O2 -Wall -Wextra -Wno-missing-field-initializers -I$NG/ngspice-src/src/osdi -I$NG/ngspice-src/src/include/ngspice -I$NG/ngspice-src/src/maths/KLU -I$NG/build/src/include -I$NG/ngspice-src/src/include -o $out/op $here/op.cpp $NG/build/src/maths/KLU/.libs/libKLU.a -ldl -lm
