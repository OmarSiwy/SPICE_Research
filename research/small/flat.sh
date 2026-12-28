#!/bin/bash
# flat.sh <cycles.tsv> <folder>: cycles an iteration of the flat list beside today's. <cycles.tsv>: EVENT=cycles:u python3 -B classes.py <cycles.tsv> <name>.tran...
# <folder> holds `tape` (zig build-exe -O ReleaseFast -target x86_64-linux-musl -mcpu znver2 tape.zig) and a `<name>.bin` a circuit (tape.py <dump> <name>.bin). perf on the path.
cd "$2" || exit 1
while IFS=$'\t' read -r name unknowns iterations steps rest; do
  [ "$name" = name ] && continue
  per=$((steps * 1000 / iterations)); n=${name%.tran}
  a=$(perf stat -x, -e cycles:u,instructions:u,branch-misses:u ./tape "$n.bin" 1000000 $per 2>&1 | grep -v off | cut -d, -f1 | tr '\n' ' ')
  b=$(perf stat -x, -e cycles:u,instructions:u,branch-misses:u ./tape "$n.bin" 3000000 $per 2>&1 | grep -v off | cut -d, -f1 | tr '\n' ' ')
  off=$(./tape "$n.bin" 10 $per 2>&1 | grep -o 'off by [^ ]*')
  echo "$name $unknowns $iterations $per $rest $a $b $off" | awk '{it=$3; m=$7/it; as=$8/it; f=$9/it; l=$10/it; o=$11/it; c=($15-$12)/2e6; i=($16-$13)/2e6; b=($17-$14)/2e6; t=as+f+l; printf "%-20s %3d %.2f | %6.0f %6.0f (%5.0f %5.0f %5.0f) %5.0f | %5.0f %5.0f %.2f | %.3f | %.2f | %s\n",$1,$2,$4/1000,m,t,as,f,l,o,c,i,b,c/t,(m+t+o)/(m+c+o),$20}'
done < "$1"
