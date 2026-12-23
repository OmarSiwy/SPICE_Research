cd /home/claude/work/r5/small
for w in 1 4 8; do gcc -O3 -march=native -ffp-contract=fast -DW=$w engine.c -o eng_c100_w$w kern/libb4.so -Wl,-rpath,$PWD/kern -lm -lpthread 2>&1 | grep -i error; gcc -O3 -march=native -DNST=100 -DSEG=10 -DW=$w engine.c -o eng_p200_w$w kern/libb4.so -Wl,-rpath,$PWD/kern -lm -lpthread 2>&1 | grep -i error; done
