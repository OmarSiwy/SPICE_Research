cd /home/claude/work/r5/small
for w in 1 4 8; do gcc -O3 -march=native -DSLEEP -DW=$w engine.c -o sl_c100_w$w kern/libb4.so -Wl,-rpath,$PWD/kern -lm -lpthread 2>&1 | grep error: | head -3; gcc -O3 -march=native -DSLEEP -DNST=100 -DSEG=10 -DW=$w engine.c -o sl_p200_w$w kern/libb4.so -Wl,-rpath,$PWD/kern -lm -lpthread 2>&1 | grep error: | head -3; done
