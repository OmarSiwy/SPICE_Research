Two files for the lead's batch; no input files. Each prints one line per thread count.
- `thin_par.c`: thin factor + solve in one fork (post_2k, chain_10k, post_200 sizes). Kill: under 5x at 16 threads at n = 10994, or slower at 4 threads than at 1 at n = 1094.
- `front_par.c`: a dense front by 8-column panels with point-to-point flags. Kill: 320/128 under 5x at 16 threads, or over 0.25 ns a pair at 1 thread.
Commands are in each file's head comment. Pin to a clean 16-core AVX-512 host; both spin.
