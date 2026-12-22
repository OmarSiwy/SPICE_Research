g++ -fopenmp -O3 -march=native -o win2 win.cpp -I. ../small/kern/libb4.so -Wl,-rpath,/home/claude/work/r5/small/kern 2>&1 | grep -E "error"
