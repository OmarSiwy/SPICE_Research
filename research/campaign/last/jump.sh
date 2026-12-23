#!/bin/bash
# r5-jump on a runner: a team alone, then two teams on the same processors (each as many threads as processors)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); n=$(nproc); gcc -O2 -pthread "$here/jump.c" -o /tmp/jump
lscpu | grep 'Model name'
/tmp/jump "$n" 1 20000; /tmp/jump "$n" 2 2000; /tmp/jump $((n / 2)) 2 20000
