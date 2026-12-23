#!/bin/sh
# One Modal CPU container, 16 or more cores (32 as r2), about 3 minutes. Run from this directory; everything prints to out.txt.
# KILL LINES (set before any real-core run):
#  K1 barrier: the best spinning barrier at 16 workers costs <= 1.0 us median and <= 2 us at the 90th percentile.
#     Above 2 us: spin-based SPMD still lives for 1k transistors and up, and tran_chain_100 needs W11 to reach 3x.
#  K2 newton: at 16 workers "phased SPMD" (spin50us+park) reaches >= 5.9x on tran_chain_100 (3x over ngspice needs it with the
#     core fixes alone), and >= 5x on tran_post_200. "partitioned" must beat "phased" by 1.15x on a tran_post case or it is closed.
#     Check first: "today" at 16 workers must stay near r2's scaling (about 1x on chain_100, 2 to 3x on chain_1k), or the emulator is wrong.
#  K3 whole cache lines: "columns and chunks on whole cache lines" beats "n/p chunks" by >= 5% on tran_chain_1k at 16, else drop the padding.
#  K4 lines: a prefetch, cldemote or a packed copy must cut the reader's ns a line by >= 20% at 100 or 550 lines across the L3
#     boundary (cpu 0 to 8), the writer's extra cost counted, else closed; "owner reads own" is the floor.
#  K5 oversubscription: "spin2us+yield" stays under 50 us a barrier with 16 threads on 8 CPUs where "spin" passes 1 ms.
set -e
gcc -O3 -march=native -pthread runtime_bench.c -o rb -lm
{ lscpu; lscpu -e; ./rb barrier 1,2,4,8,16; ./rb lines 0 1; ./rb lines 0 2; ./rb lines 0 8; ./rb lines 0 15; ./rb newton 1,2,4,8,16; ./rb over 16 8; } > out.txt 2>&1
