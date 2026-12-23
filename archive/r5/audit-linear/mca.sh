#!/bin/bash
# llvm-mca on one loop: mca.sh <binary> <start> <stop(inclusive jump)>
objdump -d --no-show-raw-insn --start-address=$2 --stop-address=$(($3+6)) $1 | awk -F'\t' '/^ *[0-9a-f]+:/{print $2}' | sed 's/<.*>//; s/^j\([a-z]*\) .*/j\1 .L0/; s/#.*//' | (echo '.L0:'; cat) | llvm-mca -mcpu=sapphirerapids -iterations=200 -bottleneck-analysis 2>&1 | grep -E "Block RThroughput|IPC|Total Cycles|Uops Per|Data Dep|Resource|Register Dep|Memory Dep" 
