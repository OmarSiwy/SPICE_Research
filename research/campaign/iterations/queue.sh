#!/bin/bash
# queue.sh <name> <command>: one counting run after another, each under ten minutes once it has the machine; output in out/.
cd "$(dirname "$0")"; mkdir -p out
exec 9> out/.queue; flock 9
/home/claude/work/build/count.sh timeout 590 "${@:2}" > "out/$1.txt" 2>&1; echo "exit $?" >> "out/$1.txt"
