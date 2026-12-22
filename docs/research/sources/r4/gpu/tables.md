### T1. Card, driver, start, launch

| Quantity | A100 | H100 | L4 |
| --- | --- | --- | --- |
| Device (driver API name) | NVIDIA A100 80GB PCIe, 108 SMs, L2 40 MiB | NVIDIA H100 80GB HBM3, 132 SMs, L2 50 MiB | NVIDIA L4, 58 SMs, L2 48 MiB |
| First CUDA call in a fresh process, ms (each process; median of n) | 207 (min 166, max 252, n=6) | 252 (min 237, max 772, n=3) | 158 (min 152, max 204, n=3) |
| Empty launch call / launch + sync, spin, us (p10 to p90 of the round trip) | 2.35 / 7.10 (6.94 to 7.36) | 1.93 / 7.44 (7.34 to 7.58) | 3.56 / 8.00 (7.22 to 8.51) |
| Empty launch call / launch + sync, yield, us (p10 to p90 of the round trip) | 2.41 / 13.36 (7.92 to 16.34) | 2.34 / 8.81 (8.61 to 9.18) | 3.43 / 14.12 (11.95 to 15.49) |
| Empty launch call / launch + sync, block, us (p10 to p90 of the round trip) | 6.06 / 84.56 (65.93 to 104.70) | 2.91 / 30.89 (25.59 to 64.53) | 5.85 / 63.94 (50.78 to 80.71) |
| Each of 64 queued empty launches, us (spin) | 2.57 | 2.13 | 3.50 |

### T2. Multiply-add rate (2 flops per FMA, 8 chains per thread, 1,048,576 threads)

| Quantity | A100 | H100 | L4 |
| --- | --- | --- | --- |
| FP64 TFLOP/s, median (min to max of 5) | 9.61 (9.60 to 9.61) | 32.44 (32.42 to 32.44) | 0.40 (0.40 to 0.40) |
| FP32 TFLOP/s, median (min to max of 5) | 19.11 (19.10 to 19.11) | 59.28 (59.28 to 59.29) | 19.51 (19.30 to 19.57) |
| FP64 : FP32 | 1 : 1.99 | 1 : 1.83 | 1 : 49.30 |

### T3. Read and copy rate against buffer size, GB/s of traffic (copy counts read plus write; corrected stride)

| Buffer per array | A100 read | H100 read | L4 read | A100 copy | H100 copy | L4 copy |
| --- | --- | --- | --- | --- | --- | --- |
| 32 KiB | 11813 | 19452 | 1563 |  |  |  |
| 128 KiB | 11815 | 19456 | 1570 |  |  |  |
| 512 KiB | 11622 | 19432 | 1583 |  |  |  |
| 2 MiB | 8535 | 17888 | 1582 |  |  |  |
| 8 MiB | 5517 | 10154 | 1568 | 4644 | 7378 | 2225 |
| 16 MiB | 5474 | 8430 | 1528 | 4067 | 7098 | 2168 |
| 32 MiB | 5229 | 8129 | 1548 | 2813 | 6373 | 537 |
| 64 MiB | 2903 | 6554 | 689 | 2512 | 4650 | 232 |
| 256 MiB | 1859 | 3290 | 258 | 1982 | 3436 | 237 |
| 1.02e+03 MiB | 1873 | 3231 | 261 | 1652 | 2948 | 240 |
| 2.05e+03 MiB | 1885 | 3239 | 262 | 1666 | 2970 | 243 |

### T4. Host-device copies, blocking `cudaMemcpy` (GB/s; latency in us for the small sizes)

| Size, kind | A100 to device | H100 to device | L4 to device | A100 to host | H100 to host | L4 to host |
| --- | --- | --- | --- | --- | --- | --- |
| 4 KiB, pinned | 10.7 us | 9.6 us | 8.6 us | 8.8 us | 8.8 us | 6.2 us |
| 64 KiB, pinned | 1059.8 us | 10.1 us | 1059.8 us | 11.3 us | 10.0 us | 11.0 us |
| 1 MiB, pinned | 1096.7 us | 29.2 us | 93.5 us | 48.4 us | 28.0 us | 86.5 us |
| 16 MiB, pinned | 26.4 GB/s | 53.6 GB/s | 12.3 GB/s | 26.0 GB/s | 53.7 GB/s | 13.1 GB/s |
| 256 MiB, pinned | 26.8 GB/s | 55.1 GB/s | 12.3 GB/s | 26.3 GB/s | 55.2 GB/s | 13.2 GB/s |
| 4 KiB, pageable | 8.9 us | 7.8 us | 7.3 us | 10.9 us | 12.1 us | 8.2 us |
| 64 KiB, pageable | 23.8 us | 25.0 us | 30.8 us | 18.9 us | 28.6 us | 25.1 us |
| 1 MiB, pageable | 101.7 us | 83.6 us | 180.9 us | 107.2 us | 167.3 us | 295.9 us |
| 16 MiB, pageable | 16.1 GB/s | 15.4 GB/s | 9.7 GB/s | 9.2 GB/s | 8.2 GB/s | 4.4 GB/s |
| 256 MiB, pageable | 10.4 GB/s | 10.1 GB/s | 9.2 GB/s | 9.5 GB/s | 8.3 GB/s | 4.5 GB/s |

### T5. One GPU thread as a serial machine: ns per dependent step, card against one core of its own host

| Chain | A100 GPU / CPU (ratio) | H100 GPU / CPU (ratio) | L4 GPU / CPU (ratio) |
| --- | --- | --- | --- |
| FP64 multiply-add in registers | 4.83 / 1.31 (3.7x) | 4.14 / 1.33 (3.1x) | 23.53 / 1.40 (16.8x) |
| FP32 multiply-add in registers | 3.15 / 1.20 (2.6x) | 2.24 / 1.33 (1.7x) | 2.18 / 1.40 (1.6x) |
| Dependent load, 4 KiB table | 27.58 / 1.64 (16.9x) | 20.02 / 2.00 (10.0x) | 19.57 / 2.10 (9.3x) |
| Dependent load, 1 MiB table | 145.00 / 12.15 (11.9x) | 132.20 / 6.97 (19.0x) | 128.60 / 8.19 (15.7x) |
| Dependent load, 16 MiB table | 150.70 / 16.28 (9.3x) | 141.40 / 31.25 (4.5x) | 131.50 / 71.71 (1.8x) |
| Dependent load, 128 MiB table | 370.70 / 142.50 (2.6x) | 303.60 / 40.06 (7.6x) | 300.80 / 75.35 (4.0x) |
| LU replay, one lane, `sram1k` (per multiply-subtract pair) | 136.3 / 0.84 (162x) | 101.9 / 0.88 (116x) | 144.3 / 1.01 (143x) |
| LU replay, one lane, `logic1k` (per multiply-subtract pair) | 145.5 / 0.85 (171x) | 109.9 / 0.90 (123x) | 149.1 / 1.03 (145x) |

### T6. Lanes: batched refactor, level kernel, lanes of one nonzero adjacent. Seconds (median of 5; spread under 3% unless noted) and time relative to one lane


`sram1k`, lanes adjacent: n = 1,730, nnz(L+U) = 47,048, F = 817,849 pairs, 183 levels

| W | A100 s (x one lane) [ps per pair-lane] | H100 s (x one lane) [ps per pair-lane] | L4 s (x one lane) [ps per pair-lane] |
| --- | --- | --- | --- |
| 1 | 0.005458 (1.00) [6.67e+03] | 0.004813 (1.00) [5.88e+03] | 0.004964 (1.00) [6.07e+03] |
| 4 | 0.004961 (0.91) [1.52e+03] | 0.004245 (0.88) [1.3e+03] | 0.004238 (0.85) [1.3e+03] |
| 16 | 0.004334 (0.79) [331] | 0.003408 (0.71) [260] | 0.003369 (0.68) [257] |
| 64 | 0.004436 (0.81) [84.8] | 0.003423 (0.71) [65.4] | 0.003281 (0.66) [62.7] |
| 256 | 0.005096 (0.93) [24.3] | 0.003828 (0.80) [18.3] | 0.004676 (0.94) [22.3] |
| 1024 | 0.01241 (2.27) [14.8] | 0.007663 (1.59) [9.15] | 0.04159 (8.38) [49.7] |
| 4096 | 0.04121 (7.55) [12.3] | 0.02241 (4.66) [6.69] | 0.2322 (46.79) [69.3] |
| One CPU core, one lane, s | 0.0006899 (0.84 ns per pair) | 0.0007181 (0.88 ns per pair) | 0.0008236 (1.01 ns per pair) |
| One CPU core, 8 lanes side by side, ns per pair-lane | 0.290 | 0.284 | 0.419 |

`sram1k`, lane-major (each lane its own array): n = 1,730, nnz(L+U) = 47,048, F = 817,849 pairs, 183 levels

| W | A100 s (x one lane) [ps per pair-lane] | H100 s (x one lane) [ps per pair-lane] | L4 s (x one lane) [ps per pair-lane] |
| --- | --- | --- | --- |
| 1 | 0.005459 (1.00) [6.68e+03] | 0.004828 (1.00) [5.9e+03] | 0.005267 (1.00) [6.44e+03] |
| 4 | 0.005421 (0.99) [1.66e+03] | 0.004562 (0.94) [1.39e+03] | 0.004712 (0.89) [1.44e+03] |
| 16 | 0.004903 (0.90) [375] | 0.003855 (0.80) [295] | 0.003998 (0.76) [306] |
| 64 | 0.005512 (1.01) [105] | 0.004018 (0.83) [76.8] | 0.005365 (1.02) [102] |
| 256 | 0.01414 (2.59) [67.5] | 0.006476 (1.34) [30.9] | 0.02732 (5.19) [130] |
| 1024 | 0.07181 (13.15) [85.7] | 0.02584 (5.35) [30.8] | 0.1722 (32.68) [206] |
| 4096 | 0.3231 (59.18) [96.4] | 0.1639 (33.95) [48.9] | 0.7346 (139.50) [219] |
| One CPU core, one lane, s | 0.0006899 (0.84 ns per pair) | 0.0007181 (0.88 ns per pair) | 0.0008236 (1.01 ns per pair) |
| One CPU core, 8 lanes side by side, ns per pair-lane | 0.290 | 0.284 | 0.419 |

`logic1k`, lanes adjacent: n = 3,912, nnz(L+U) = 96,490, F = 1,815,729 pairs, 279 levels

| W | A100 s (x one lane) [ps per pair-lane] | H100 s (x one lane) [ps per pair-lane] | L4 s (x one lane) [ps per pair-lane] |
| --- | --- | --- | --- |
| 1 | 0.009018 (1.00) [4.97e+03] | 0.007881 (1.00) [4.34e+03] | 0.007781 (1.00) [4.29e+03] |
| 4 | 0.00799 (0.89) [1.1e+03] | 0.006844 (0.87) [942] | 0.006662 (0.86) [917] |
| 16 | 0.00749 (0.83) [258] | 0.005971 (0.76) [206] | 0.005584 (0.72) [192] |
| 64 | 0.00788 (0.87) [67.8] | 0.006135 (0.78) [52.8] | 0.006146 (0.79) [52.9] |
| 256 | 0.009688 (1.07) [20.8] | 0.006938 (0.88) [14.9] | 0.01124 (1.45) [24.2] |
| 1024 | 0.02612 (2.90) [14] | 0.0158 (2.00) [8.5] | 0.111 (14.26) [59.7] |
| 4096 | 0.09007 (9.99) [12.1] | 0.04865 (6.17) [6.54] | 0.527 (67.73) [70.9] |
| One CPU core, one lane, s | 0.001549 (0.85 ns per pair) | 0.001629 (0.90 ns per pair) | 0.001863 (1.03 ns per pair) |
| One CPU core, 8 lanes side by side, ns per pair-lane | 0.291 | 0.315 | 0.422 |

`sram10k`, lanes adjacent: n = 17,042, nnz(L+U) = 885,940, F = 47,230,597 pairs, 919 levels

| W | A100 s (x one lane) [ps per pair-lane] | H100 s (x one lane) [ps per pair-lane] | L4 s (x one lane) [ps per pair-lane] |
| --- | --- | --- | --- |
| 1 | 0.1621 (1.00) [3.43e+03] | 0.1273 (1.00) [2.69e+03] | 0.1303 (1.00) [2.76e+03] |
| 4 | 0.1245 (0.77) [659] | 0.09096 (0.71) [481] | 0.103 (0.79) [545] |
| 16 | 0.08823 (0.54) [117] | 0.06322 (0.50) [83.7] | 0.06752 (0.52) [89.4] |
| 64 | 0.1105 (0.68) [36.6] | 0.07127 (0.56) [23.6] | 0.1427 (1.10) [47.2] |
| 256 | 0.1973 (1.22) [16.3] | 0.1313 (1.03) [10.9] | 0.837 (6.43) [69.2] |
| 1024 | 0.575 (3.55) [11.9] | 0.2994 (2.35) [6.19] | skipped (time) |
| 4096 | 2.192 (13.52) [11.3] | 1.15 (9.04) [5.95] |  |
| One CPU core, one lane, s | 0.03768 (0.80 ns per pair) | 0.0458 (0.97 ns per pair) | 0.04475 (0.95 ns per pair) |
| One CPU core, 8 lanes side by side, ns per pair-lane | 0.295 | 0.341 | 0.508 |

`sram10k`, lane-major (each lane its own array): n = 17,042, nnz(L+U) = 885,940, F = 47,230,597 pairs, 919 levels

| W | A100 s (x one lane) [ps per pair-lane] | H100 s (x one lane) [ps per pair-lane] | L4 s (x one lane) [ps per pair-lane] |
| --- | --- | --- | --- |
| 1 | 0.166 (1.00) [3.52e+03] | 0.1275 (1.00) [2.7e+03] | 0.1303 (1.00) [2.76e+03] |
| 4 | 0.135 (0.81) [714] | 0.09668 (0.76) [512] | 0.1086 (0.83) [575] |
| 16 | 0.09609 (0.58) [127] | 0.06727 (0.53) [89] | 0.1035 (0.79) [137] |
| 64 | 0.2846 (1.71) [94.2] | 0.1296 (1.02) [42.9] | 0.6173 (4.74) [204] |
| 256 | 1.356 (8.17) [112] | 0.4641 (3.64) [38.4] | 3.781 (29.03) [313] |
| 1024 | skipped (time) | 2.182 (17.11) [45.1] | skipped (time) |
| 4096 |  | skipped (time) |  |
| One CPU core, one lane, s | 0.03768 (0.80 ns per pair) | 0.0458 (0.97 ns per pair) | 0.04475 (0.95 ns per pair) |
| One CPU core, 8 lanes side by side, ns per pair-lane | 0.295 | 0.341 | 0.508 |

`logic10k`, lanes adjacent: n = 38,110, nnz(L+U) = 1,731,738, F = 170,306,648 pairs, 929 levels

| W | A100 s (x one lane) [ps per pair-lane] | H100 s (x one lane) [ps per pair-lane] | L4 s (x one lane) [ps per pair-lane] |
| --- | --- | --- | --- |
| 1 | 0.3085 (1.00) [1.81e+03] | 0.237 (1.00) [1.39e+03] | 0.237 (1.00) [1.39e+03] |
| 4 | 0.2357 (0.76) [346] | 0.1653 (0.70) [243] | 0.1877 (0.79) [275] |
| 16 | 0.2411 (0.78) [88.5] | 0.1643 (0.69) [60.3] | 0.1782 (0.75) [65.4] |
| 64 | 0.2732 (0.89) [25.1] | 0.1967 (0.83) [18] | 0.7889 (3.33) [72.4] |
| 256 | 0.5329 (1.73) [12.2] | 0.3143 (1.33) [7.21] | skipped (time) |
| 1024 | 1.999 (6.48) [11.5] | 1.047 (4.42) [6] |  |
| One CPU core, one lane, s | 0.1254 (0.74 ns per pair) | 0.1764 (1.04 ns per pair) | 0.1608 (0.94 ns per pair) |
| One CPU core, 8 lanes side by side, ns per pair-lane | 0.332 | 0.397 | 0.528 |

`asic100k`, lanes adjacent: n = 99,340, nnz(L+U) = 3,525,524, F = 301,064,550 pairs, 1002 levels

| W | A100 s (x one lane) [ps per pair-lane] | H100 s (x one lane) [ps per pair-lane] | L4 s (x one lane) [ps per pair-lane] |
| --- | --- | --- | --- |
| 1 | 0.7892 (1.00) [2.62e+03] | 0.618 (1.00) [2.05e+03] | 0.6878 (1.00) [2.28e+03] |
| 4 | 0.8872 (1.12) [737] | 0.6551 (1.06) [544] | 0.7244 (1.05) [602] |
| 16 | 0.9505 (1.20) [197] | 0.7624 (1.23) [158] | 0.9119 (1.33) [189] |
| 64 | 0.9849 (1.25) [51.1] | 0.7525 (1.22) [39.1] | 1.884 (2.74) [97.8] |
| 256 | 1.452 (1.84) [18.8] | 1.005 (1.63) [13] | 5.847 (8.50) [75.9] |
| One CPU core, one lane, s | 0.3415 (1.13 ns per pair) | 0.3169 (1.05 ns per pair) | 0.2951 (0.98 ns per pair) |
| One CPU core, 8 lanes side by side, ns per pair-lane | 0.691 | 0.420 | 0.589 |

Serial kernel (one thread replays the whole program for its lane), seconds:

| Deck, layout, W | A100 | H100 | L4 |
| --- | --- | --- | --- |
| sram1k, inter, 1 | 0.1115 (1.00) | 0.08332 (1.00) | 0.118 (1.00) |
| sram1k, inter, 4 | 0.1822 (1.64) | 0.1499 (1.80) | 0.1809 (1.53) |
| sram1k, inter, 16 | 0.1948 (1.75) | 0.174 (2.09) | 0.1854 (1.57) |
| sram1k, inter, 64 | 0.2028 (1.82) | 0.1809 (2.17) | 0.1867 (1.58) |
| sram1k, inter, 256 | 0.2261 (2.03) | 0.1995 (2.39) | 0.2046 (1.73) |
| sram1k, inter, 1024 | 0.3936 (3.53) | 0.3334 (4.00) | 0.2917 (2.47) |
| sram1k, inter, 4096 | 0.4539 (4.07) | 0.3785 (4.54) | 0.4118 (3.49) |
| sram1k, major, 1 | 0.1115 (1.00) | 0.08332 (1.00) | 0.118 (1.00) |
| sram1k, major, 4 | 0.1287 (1.15) | 0.1073 (1.29) | 0.126 (1.07) |
| sram1k, major, 16 | 0.1534 (1.38) | 0.1284 (1.54) | 0.1468 (1.24) |
| sram1k, major, 64 | 0.2086 (1.87) | 0.1667 (2.00) | 0.1849 (1.57) |
| sram1k, major, 256 | 0.2539 (2.28) | 0.2018 (2.42) | 0.2161 (1.83) |
| sram1k, major, 1024 | 0.322 (2.89) | 0.2585 (3.10) | 0.3064 (2.60) |
| sram1k, major, 4096 | 0.3817 (3.42) | 0.2639 (3.17) | 0.6756 (5.72) |
| logic1k, inter, 1 | 0.2643 (1.00) | 0.1996 (1.00) | 0.2708 (1.00) |
| logic1k, inter, 4 | 0.4205 (1.59) | 0.3608 (1.81) | 0.4065 (1.50) |
| logic1k, inter, 16 | 0.4471 (1.69) | 0.3924 (1.97) | 0.4124 (1.52) |
| logic1k, inter, 64 | 0.48 (1.82) | 0.4257 (2.13) | 0.4538 (1.68) |
| logic1k, inter, 256 | 0.5724 (2.17) | 0.4923 (2.47) | 0.4739 (1.75) |
| logic1k, inter, 1024 | 0.9324 (3.53) | 0.8022 (4.02) | 0.7269 (2.68) |

### T7. Triangular solve with a shared factor: (nonzero, right-hand side) pairs per second; U-solve unless noted


`sram10k`: n = 17,042, nnz(U) off-diagonal = 434,449; levels: rows 920, 16-row panels 77, inverted supernode blocks 31; 14,058 supernodes, widest 211

| Form, W | A100 s; pairs/s; x one core | H100 s; pairs/s; x one core | L4 s; pairs/s; x one core |
| --- | --- | --- | --- |
| row gather, 1 | 16.6 ms; 2.62e+07; 0.0339 | 14.6 ms; 2.98e+07; 0.0404 | 15.2 ms; 2.85e+07; 0.0465 |
| row gather, 16 | 17.3 ms; 4.02e+08; 0.52 | 15 ms; 4.64e+08; 0.629 | 15.8 ms; 4.4e+08; 0.717 |
| row gather, 64 | 16.7 ms; 1.67e+09; 2.16 | 14.2 ms; 1.96e+09; 2.65 | 15.1 ms; 1.84e+09; 2.99 |
| row gather, 256 | 22.2 ms; 5.02e+09; 6.5 | 18.9 ms; 5.88e+09; 7.97 | 16 ms; 6.93e+09; 11.3 |
| row gather, 1024 | 22 ms; 2.02e+10; 26.2 | 18.9 ms; 2.35e+10; 31.9 | 25.2 ms; 1.77e+10; 28.8 |
| row gather, 4096 | 23.4 ms; 7.59e+10; 98.2 | 19 ms; 9.34e+10; 127 | 27.6 ms; 6.44e+10; 105 |
| row gather, 16384 | 45.6 ms; 1.56e+11; 240 | 30.4 ms; 2.34e+11; 317 | 129 ms; 5.51e+10; 89.7 |
| 16-row panels, 1 | 6.96 ms; 6.24e+07; 0.0808 | 6.99 ms; 6.22e+07; 0.0843 | 6.86 ms; 6.34e+07; 0.103 |
| 16-row panels, 16 | 5.72 ms; 1.21e+09; 1.57 | 5.81 ms; 1.2e+09; 1.62 | 5.73 ms; 1.21e+09; 1.98 |
| 16-row panels, 64 | 5.53 ms; 5.03e+09; 6.5 | 5.54 ms; 5.02e+09; 6.81 | 6.55 ms; 4.24e+09; 6.91 |
| 16-row panels, 256 | 8.9 ms; 1.25e+10; 16.2 | 8.58 ms; 1.3e+10; 17.6 | 11.1 ms; 1e+10; 16.3 |
| 16-row panels, 1024 | 8.33 ms; 5.34e+10; 69.1 | 8.47 ms; 5.25e+10; 71.2 | 14.6 ms; 3.04e+10; 49.5 |
| 16-row panels, 4096 | 9.58 ms; 1.86e+11; 240 | 8.82 ms; 2.02e+11; 274 | 19.7 ms; 9.03e+10; 147 |
| 16-row panels, 16384 | 17.2 ms; 4.14e+11; 638 | 11.8 ms; 6.04e+11; 819 | 74 ms; 9.62e+10; 157 |
| inverted blocks, 1 | 2.84 ms; 1.59e+08; 0.198 | 2.8 ms; 1.61e+08; 0.21 | 2.78 ms; 1.62e+08; 0.254 |
| inverted blocks, 16 | 1.98 ms; 3.66e+09; 4.55 | 1.95 ms; 3.7e+09; 4.83 | 1.98 ms; 3.65e+09; 5.72 |
| inverted blocks, 64 | 1.98 ms; 1.46e+10; 18.1 | 1.92 ms; 1.5e+10; 19.6 | 2.61 ms; 1.11e+10; 17.4 |
| inverted blocks, 256 | 3.18 ms; 3.64e+10; 45.3 | 2.97 ms; 3.89e+10; 50.8 | 4.69 ms; 2.47e+10; 38.7 |
| inverted blocks, 1024 | 3.27 ms; 1.42e+11; 176 | 2.98 ms; 1.55e+11; 203 | 5.67 ms; 8.16e+10; 128 |
| inverted blocks, 4096 | 5.29 ms; 3.49e+11; 435 | 3.7 ms; 5e+11; 653 | 17.4 ms; 1.06e+11; 166 |
| inverted blocks, 16384 | 17.3 ms; 4.27e+11; 633 | 10.7 ms; 6.92e+11; 902 | 82.4 ms; 8.98e+10; 141 |
| L and U, row gather, 1 | 43.5 ms; 2e+07; 0.0259 | 38.1 ms; 2.28e+07; 0.0309 | 40.8 ms; 2.13e+07; 0.0347 |
| L and U, row gather, 16 | 49.1 ms; 2.83e+08; 0.367 | 42.2 ms; 3.3e+08; 0.447 | 45.2 ms; 3.08e+08; 0.501 |
| L and U, row gather, 64 | 50.3 ms; 1.1e+09; 1.43 | 40.7 ms; 1.37e+09; 1.85 | 44.1 ms; 1.26e+09; 2.05 |
| L and U, row gather, 256 | 63.2 ms; 3.52e+09; 4.55 | 53.8 ms; 4.14e+09; 5.61 | 49.7 ms; 4.48e+09; 7.29 |
| L and U, row gather, 1024 | 63.3 ms; 1.41e+10; 18.2 | 54.4 ms; 1.64e+10; 22.2 | 72.4 ms; 1.23e+10; 20 |
| L and U, row gather, 4096 | 71.5 ms; 4.98e+10; 64.4 | 57.3 ms; 6.21e+10; 84.2 | 84 ms; 4.24e+10; 69 |
| L and U, row gather, 16384 | 137 ms; 1.04e+11; 160 | 94 ms; 1.51e+11; 205 | 312 ms; 4.57e+10; 74.4 |
| One CPU core, 1 rhs: ms; pairs/s | 0.669 ms; 6.49e+08 | 0.589 ms; 7.37e+08 | 0.708 ms; 6.14e+08 |
| One CPU core, 8 rhs side by side: pairs/s | 3.85e+09 | 4.69e+09 | 3.75e+09 |

`sram10knd`: n = 17,042, nnz(U) off-diagonal = 423,789; levels: rows 404, 16-row panels 55, inverted supernode blocks 40; 13,741 supernodes, widest 191

| Form, W | A100 s; pairs/s; x one core | H100 s; pairs/s; x one core | L4 s; pairs/s; x one core |
| --- | --- | --- | --- |
| row gather, 1 | 7.16 ms; 5.92e+07; 0.0783 | 6.39 ms; 6.63e+07; 0.0933 | 6.56 ms; 6.46e+07; 0.101 |
| row gather, 16 | 7.31 ms; 9.28e+08; 1.23 | 6.24 ms; 1.09e+09; 1.53 | 6.61 ms; 1.03e+09; 1.6 |
| row gather, 64 | 7 ms; 3.87e+09; 5.12 | 5.96 ms; 4.55e+09; 6.4 | 6.39 ms; 4.25e+09; 6.61 |
| row gather, 256 | 9.52 ms; 1.14e+10; 15.1 | 8.03 ms; 1.35e+10; 19 | 6.92 ms; 1.57e+10; 24.4 |
| row gather, 1024 | 9.72 ms; 4.46e+10; 59.1 | 8.09 ms; 5.36e+10; 75.5 | 11.1 ms; 3.91e+10; 60.8 |
| row gather, 4096 | 13.2 ms; 1.31e+11; 174 | 9.43 ms; 1.84e+11; 259 | 28.3 ms; 6.13e+10; 95.5 |
| 16-row panels, 1 | 4.13 ms; 1.02e+08; 0.136 | 4.09 ms; 1.04e+08; 0.146 | 4.07 ms; 1.04e+08; 0.162 |
| 16-row panels, 16 | 3.04 ms; 2.23e+09; 2.95 | 3.05 ms; 2.22e+09; 3.13 | 3.06 ms; 2.22e+09; 3.45 |
| 16-row panels, 64 | 2.97 ms; 9.13e+09; 12.1 | 2.94 ms; 9.24e+09; 13 | 3.34 ms; 8.12e+09; 12.6 |
| 16-row panels, 256 | 4.6 ms; 2.36e+10; 31.2 | 4.55 ms; 2.39e+10; 33.6 | 4.38 ms; 2.48e+10; 38.6 |
| 16-row panels, 1024 | 4.87 ms; 8.92e+10; 118 | 4.66 ms; 9.32e+10; 131 | 8.29 ms; 5.23e+10; 81.5 |
| 16-row panels, 4096 | 7.44 ms; 2.33e+11; 309 | 5.95 ms; 2.92e+11; 410 | 23.6 ms; 7.35e+10; 114 |
| inverted blocks, 1 | 3.22 ms; 1.37e+08; 0.174 | 3.15 ms; 1.4e+08; 0.189 | 3.15 ms; 1.4e+08; 0.21 |
| inverted blocks, 16 | 2.09 ms; 3.37e+09; 4.29 | 2.06 ms; 3.42e+09; 4.62 | 2.1 ms; 3.36e+09; 5.03 |
| inverted blocks, 64 | 2.29 ms; 1.23e+10; 15.7 | 1.92 ms; 1.47e+10; 19.9 | 2.26 ms; 1.25e+10; 18.7 |
| inverted blocks, 256 | 3.27 ms; 3.45e+10; 43.9 | 3.02 ms; 3.73e+10; 50.5 | 4.69 ms; 2.41e+10; 36 |
| inverted blocks, 1024 | 3.56 ms; 1.27e+11; 161 | 3.17 ms; 1.42e+11; 192 | 6.17 ms; 7.32e+10; 110 |
| inverted blocks, 4096 | 6.42 ms; 2.81e+11; 358 | 4.6 ms; 3.93e+11; 531 | 21.8 ms; 8.28e+10; 124 |
| L and U, row gather, 1 | 22.6 ms; 3.75e+07; 0.0497 | 19.9 ms; 4.26e+07; 0.0599 | 21.1 ms; 4.01e+07; 0.0624 |
| L and U, row gather, 16 | 24.8 ms; 5.48e+08; 0.725 | 21.1 ms; 6.42e+08; 0.904 | 22.7 ms; 5.97e+08; 0.93 |
| L and U, row gather, 64 | 24 ms; 2.26e+09; 2.99 | 20.2 ms; 2.68e+09; 3.77 | 22 ms; 2.46e+09; 3.84 |
| L and U, row gather, 256 | 31.8 ms; 6.82e+09; 9.03 | 26.8 ms; 8.08e+09; 11.4 | 27.3 ms; 7.95e+09; 12.4 |
| L and U, row gather, 1024 | 32.9 ms; 2.64e+10; 34.9 | 27.6 ms; 3.15e+10; 44.3 | 37.3 ms; 2.33e+10; 36.3 |
| L and U, row gather, 4096 | 46.5 ms; 7.47e+10; 98.9 | 33.6 ms; 1.03e+11; 145 | 77.4 ms; 4.49e+10; 69.9 |
| One CPU core, 1 rhs: ms; pairs/s | 0.561 ms; 7.56e+08 | 0.596 ms; 7.11e+08 | 0.66 ms; 6.42e+08 |
| One CPU core, 8 rhs side by side: pairs/s | 4.77e+09 | 4.47e+09 | 3.79e+09 |

`logic10k`: n = 38,110, nnz(U) off-diagonal = 846,814; levels: rows 930, 16-row panels 82, inverted supernode blocks 31; 32,472 supernodes, widest 515

| Form, W | A100 s; pairs/s; x one core | H100 s; pairs/s; x one core | L4 s; pairs/s; x one core |
| --- | --- | --- | --- |
| row gather, 1 | 28.5 ms; 2.97e+07; 0.0405 | 25 ms; 3.38e+07; 0.049 | 27.1 ms; 3.12e+07; 0.0512 |
| row gather, 16 | 32.1 ms; 4.22e+08; 0.575 | 27.5 ms; 4.93e+08; 0.714 | 29.9 ms; 4.54e+08; 0.744 |
| row gather, 64 | 44.8 ms; 1.21e+09; 1.65 | 32.5 ms; 1.67e+09; 2.42 | 29.7 ms; 1.83e+09; 2.99 |
| row gather, 256 | 42.7 ms; 5.07e+09; 6.91 | 36.5 ms; 5.94e+09; 8.61 | 49.1 ms; 4.41e+09; 7.24 |
| row gather, 1024 | 42.4 ms; 2.04e+10; 27.8 | 36.4 ms; 2.38e+10; 34.5 | 49.9 ms; 1.74e+10; 28.5 |
| row gather, 4096 | 54 ms; 6.42e+10; 87.5 | 40.8 ms; 8.5e+10; 123 | 70.1 ms; 4.95e+10; 81.2 |
| 16-row panels, 1 | 12.2 ms; 6.96e+07; 0.0948 | 12.3 ms; 6.86e+07; 0.0993 | 12 ms; 7.03e+07; 0.115 |
| 16-row panels, 16 | 11.2 ms; 1.21e+09; 1.65 | 11.4 ms; 1.19e+09; 1.72 | 11.4 ms; 1.19e+09; 1.95 |
| 16-row panels, 64 | 18.4 ms; 2.95e+09; 4.02 | 14.1 ms; 3.85e+09; 5.58 | 12.8 ms; 4.22e+09; 6.92 |
| 16-row panels, 256 | 17.2 ms; 1.26e+10; 17.1 | 17.4 ms; 1.25e+10; 18.1 | 26 ms; 8.34e+09; 13.7 |
| 16-row panels, 1024 | 17.4 ms; 4.99e+10; 68 | 17.6 ms; 4.93e+10; 71.4 | 28.2 ms; 3.07e+10; 50.4 |
| 16-row panels, 4096 | 21 ms; 1.65e+11; 225 | 19.2 ms; 1.8e+11; 261 | 50.5 ms; 6.86e+10; 113 |
| inverted blocks, 1 | 3.23 ms; 2.74e+08; 0.357 | 3.19 ms; 2.77e+08; 0.384 | 3.11 ms; 2.84e+08; 0.446 |
| inverted blocks, 16 | 2.54 ms; 5.57e+09; 7.26 | 2.4 ms; 5.9e+09; 8.18 | 2.42 ms; 5.86e+09; 9.2 |
| inverted blocks, 64 | 4.23 ms; 1.34e+10; 17.4 | 3.63 ms; 1.56e+10; 21.6 | 3.8 ms; 1.49e+10; 23.4 |
| inverted blocks, 256 | 4.03 ms; 5.62e+10; 73.3 | 3.76 ms; 6.03e+10; 83.5 | 5.84 ms; 3.88e+10; 60.9 |
| inverted blocks, 1024 | 5.18 ms; 1.75e+11; 228 | 4.42 ms; 2.05e+11; 284 | 11.1 ms; 8.17e+10; 128 |
| inverted blocks, 4096 | 10.9 ms; 3.31e+11; 432 | 7.63 ms; 4.75e+11; 658 | 41.7 ms; 8.69e+10; 136 |
| L and U, row gather, 1 | 95.3 ms; 1.78e+07; 0.0242 | 69.6 ms; 2.43e+07; 0.0352 | 73.7 ms; 2.3e+07; 0.0377 |
| L and U, row gather, 16 | 114 ms; 2.38e+08; 0.325 | 91.4 ms; 2.96e+08; 0.429 | 84.5 ms; 3.21e+08; 0.526 |
| L and U, row gather, 64 | 125 ms; 8.67e+08; 1.18 | 99.8 ms; 1.09e+09; 1.57 | 84.1 ms; 1.29e+09; 2.11 |
| L and U, row gather, 256 | 120 ms; 3.62e+09; 4.94 | 102 ms; 4.25e+09; 6.16 | 138 ms; 3.15e+09; 5.17 |
| L and U, row gather, 1024 | 122 ms; 1.43e+10; 19.4 | 104 ms; 1.67e+10; 24.2 | 142 ms; 1.22e+10; 20.1 |
| L and U, row gather, 4096 | 155 ms; 4.48e+10; 61.1 | 115 ms; 6.01e+10; 87 | 197 ms; 3.52e+10; 57.7 |
| One CPU core, 1 rhs: ms; pairs/s | 1.15 ms; 7.34e+08 | 1.23 ms; 6.91e+08 | 1.39 ms; 6.1e+08 |
| One CPU core, 8 rhs side by side: pairs/s | 4.73e+09 | 4.52e+09 | 3.28e+09 |

`asic100k`: n = 99,340, nnz(U) off-diagonal = 1,713,092; levels: rows 1003, 16-row panels 112, inverted supernode blocks 68; 86,211 supernodes, widest 454

| Form, W | A100 s; pairs/s; x one core | H100 s; pairs/s; x one core | L4 s; pairs/s; x one core |
| --- | --- | --- | --- |
| row gather, 1 | 56.9 ms; 3.01e+07; 0.0409 | 44 ms; 3.9e+07; 0.0555 | 34.5 ms; 4.97e+07; 0.109 |
| row gather, 16 | 63.7 ms; 4.3e+08; 0.585 | 47.3 ms; 5.79e+08; 0.825 | 38 ms; 7.21e+08; 1.58 |
| row gather, 64 | 56.4 ms; 1.95e+09; 2.64 | 41.7 ms; 2.63e+09; 3.75 | 57.1 ms; 1.92e+09; 4.21 |
| row gather, 256 | 52 ms; 8.43e+09; 11.4 | 43.6 ms; 1.01e+10; 14.3 | 60.3 ms; 7.27e+09; 15.9 |
| row gather, 1024 | 54.4 ms; 3.22e+10; 43.8 | 44.3 ms; 3.96e+10; 56.4 | 63.2 ms; 2.78e+10; 60.8 |
| row gather, 4096 | 74.8 ms; 9.38e+10; 127 | 55.3 ms; 1.27e+11; 181 | 132 ms; 5.3e+10; 116 |
| row gather, 16384 | 153 ms; 1.83e+11; 469 | 95.5 ms; 2.94e+11; 418 |  |
| 16-row panels, 1 | 28.5 ms; 6.01e+07; 0.0817 | 23 ms; 7.46e+07; 0.106 | 19.6 ms; 8.75e+07; 0.192 |
| 16-row panels, 16 | 30.2 ms; 9.08e+08; 1.23 | 26 ms; 1.05e+09; 1.5 | 16.7 ms; 1.64e+09; 3.6 |
| 16-row panels, 64 | 28 ms; 3.92e+09; 5.33 | 24.6 ms; 4.46e+09; 6.36 | 34 ms; 3.22e+09; 7.06 |
| 16-row panels, 256 | 26.2 ms; 1.67e+10; 22.7 | 24.7 ms; 1.77e+10; 25.2 | 38.8 ms; 1.13e+10; 24.8 |
| 16-row panels, 1024 | 26.4 ms; 6.64e+10; 90.2 | 25 ms; 7.01e+10; 99.8 | 47.2 ms; 3.72e+10; 81.4 |
| 16-row panels, 4096 | 34.7 ms; 2.02e+11; 274 | 28.5 ms; 2.46e+11; 350 | 101 ms; 6.97e+10; 153 |
| 16-row panels, 16384 | 86.2 ms; 3.26e+11; 834 | 56.2 ms; 5e+11; 712 |  |
| inverted blocks, 1 | 20.6 ms; 8.8e+07; 0.113 | 15 ms; 1.21e+08; 0.163 | 12.7 ms; 1.42e+08; 0.295 |
| inverted blocks, 16 | 17.8 ms; 1.63e+09; 2.1 | 15.2 ms; 1.9e+09; 2.56 | 13.5 ms; 2.14e+09; 4.44 |
| inverted blocks, 64 | 16.2 ms; 7.16e+09; 9.19 | 13.9 ms; 8.37e+09; 11.3 | 19.4 ms; 5.99e+09; 12.4 |
| inverted blocks, 256 | 15.6 ms; 2.97e+10; 38.1 | 14 ms; 3.31e+10; 44.6 | 23.2 ms; 2e+10; 41.5 |
| inverted blocks, 1024 | 16.4 ms; 1.13e+11; 145 | 14.4 ms; 1.29e+11; 173 | 32.1 ms; 5.78e+10; 120 |
| inverted blocks, 4096 | 28.5 ms; 2.6e+11; 334 | 19.9 ms; 3.72e+11; 501 | 93.4 ms; 7.95e+10; 164 |
| inverted blocks, 16384 | 88.8 ms; 3.34e+11; 809 | 54.9 ms; 5.41e+11; 729 |  |
| L and U, row gather, 1 | 205 ms; 1.67e+07; 0.0227 | 160 ms; 2.14e+07; 0.0305 | 147 ms; 2.33e+07; 0.051 |
| L and U, row gather, 16 | 220 ms; 2.49e+08; 0.339 | 171 ms; 3.21e+08; 0.457 | 230 ms; 2.38e+08; 0.522 |
| L and U, row gather, 64 | 225 ms; 9.73e+08; 1.32 | 172 ms; 1.28e+09; 1.82 | 223 ms; 9.84e+08; 2.15 |
| L and U, row gather, 256 | 219 ms; 4e+09; 5.43 | 184 ms; 4.76e+09; 6.79 | 238 ms; 3.69e+09; 8.09 |
| L and U, row gather, 1024 | 235 ms; 1.49e+10; 20.3 | 195 ms; 1.8e+10; 25.6 | 253 ms; 1.39e+10; 30.4 |
| L and U, row gather, 4096 | 322 ms; 4.36e+10; 59.2 | 242 ms; 5.79e+10; 82.5 | 412 ms; 3.41e+10; 74.6 |
| L and U, row gather, 16384 | 493 ms; 1.14e+11; 291 | 341 ms; 1.65e+11; 235 |  |
| One CPU core, 1 rhs: ms; pairs/s | 4.38 ms; 3.91e+08 | 2.44 ms; 7.02e+08 | 3.75 ms; 4.57e+08 |
| One CPU core, 8 rhs side by side: pairs/s | 2.38e+09 | 4.43e+09 | 2.74e+09 |

### T8. Device-evaluation stand-in (24 stages; see text): microseconds per call and ratios


f64:

| Instances | A100 kernel us; round trip us; ns per instance; x one core (round trip); x 8 threads (round trip) | H100 kernel us; round trip us; ns per instance; x one core (round trip); x 8 threads (round trip) | L4 kernel us; round trip us; ns per instance; x one core (round trip); x 8 threads (round trip) |
| --- | --- | --- | --- |
| 1 | 34.94; 53.19; 3.49e+04; 0.0232; 0.00312 | 23.9; 33.98; 2.39e+04; 0.0372; 0.00523 | 93.65; 109.5; 9.36e+04; 0.0157; 0.00203 |
| 16 | 35.18; 53.27; 2.2e+03; 0.371; 0.0499 | 24.01; 34.79; 1.5e+03; 0.581; 0.0817 | 95.3; 112.4; 5.96e+03; 0.245; 0.0317 |
| 64 | 36.4; 54.24; 569; 1.46; 0.196 | 24.82; 43.79; 388; 1.85; 0.26 | 134; 153.6; 2.09e+03; 0.718; 0.0928 |
| 256 | 38.36; 59.31; 150; 5.33; 0.717 | 25.92; 47.02; 101; 6.88; 0.967 | 241.2; 266.8; 942; 1.65; 0.214 |
| 1,024 | 38.42; 61.38; 37.5; 20.6; 2.77 | 27.05; 51.17; 26.4; 25.3; 3.56 | 241.8; 272.8; 236; 6.47; 0.836 |
| 4,096 | 38.5; 95.17; 9.4; 53.1; 7.15 | 26.95; 61.43; 6.58; 84.2; 11.8 | 243.2; 318.4; 59.4; 22.2; 2.87 |
| 16,384 | 67.64; 213.9; 4.13; 94.6; 12.7 | 29.59; 105.4; 1.81; 196; 27.6 | 702.5; 962.4; 42.9; 29.3; 3.79 |
| 65,536 | 141.7; 665.5; 2.16; 122; 16.4 | 49.4; 291.7; 0.754; 284; 39.9 | 2090; 3082; 31.9; 36.6; 4.74 |
| 262,144 | 471.9; 2505; 1.8; 129; 17.4 | 150; 1081; 0.572; 306; 43.1 | 8314; 1.224e+04; 31.7; 36.9; 4.77 |
| 1,048,576 | 1806; 9905; 1.72; 131; 17.6 | 531.2; 4184; 0.507; 317; 44.5 | 3.276e+04; 4.844e+04; 31.2; 37.3; 4.82 |
| Host: ns per instance, one core; 8 threads | 1235; 166 | 1264; 178 | 1723; 223 |
| Empty launch + sync in this process, us | 7.75 | 7.09 | 8.25 |

f32:

| Instances | A100 kernel us; round trip us; ns per instance; x one core (round trip); x 8 threads (round trip) | H100 kernel us; round trip us; ns per instance; x one core (round trip); x 8 threads (round trip) | L4 kernel us; round trip us; ns per instance; x one core (round trip); x 8 threads (round trip) |
| --- | --- | --- | --- |
| 1 | 25.01; 39.88; 2.5e+04; 0.0302; 0.00406 | 18.55; 36.81; 1.86e+04; 0.0336; 0.00457 | 19.16; 34.62; 1.92e+04; 0.0467; 0.00635 |
| 16 | 25.2; 39.91; 1.58e+03; 0.482; 0.0649 | 18.6; 36.83; 1.16e+03; 0.537; 0.0732 | 19.82; 35.66; 1.24e+03; 0.726; 0.0987 |
| 64 | 26.03; 40.91; 407; 1.88; 0.253 | 19.09; 37.8; 298; 2.09; 0.285 | 20.55; 36.17; 321; 2.86; 0.389 |
| 256 | 27.44; 49.07; 107; 6.28; 0.845 | 19.95; 37.87; 77.9; 8.36; 1.14 | 21.22; 39.87; 82.9; 10.4; 1.41 |
| 1,024 | 27.51; 52.19; 26.9; 23.6; 3.18 | 20.01; 39.87; 19.5; 31.7; 4.32 | 21.43; 42.89; 20.9; 38.6; 5.25 |
| 4,096 | 27.57; 63.35; 6.73; 77.8; 10.5 | 20.12; 45.01; 4.91; 112; 15.3 | 23.03; 64.92; 5.62; 102; 13.9 |
| 16,384 | 33.67; 108.4; 2.06; 182; 24.5 | 21.76; 66.55; 1.33; 304; 41.5 | 30.66; 166.6; 1.87; 159; 21.6 |
| 65,536 | 58; 318.4; 0.885; 248; 33.4 | 36.31; 168.8; 0.554; 480; 65.4 | 73.68; 582.9; 1.12; 182; 24.7 |
| 262,144 | 175.4; 1152; 0.669; 274; 36.9 | 78.27; 550.8; 0.299; 588; 80.1 | 197.2; 2155; 0.752; 197; 26.8 |
| 1,048,576 | 650.6; 4505; 0.62; 280; 37.7 | 267.8; 2128; 0.255; 609; 83 | 788.3; 8628; 0.752; 196; 26.7 |
| Host: ns per instance, one core; 8 threads | 1203; 162 | 1236; 168 | 1617; 220 |
| Empty launch + sync in this process, us | 8.71 | 7.86 | 8.13 |

### T9. Dense matrix product, GFLOP/s (2n^3 over median time of 5)

| Routine, n | A100 | H100 | L4 |
| --- | --- | --- | --- |
| DGEMM native, 1000 | 13,058 (probe 7.3e-16) | 37,188 | 376 (probe 8.9e-16) |
| DGEMM native, 2000 | 16,844 (probe 1.5e-15) | 55,062 | 387 (probe 1.5e-15) |
| DGEMM native, 4000 | 17,798 (probe 2.5e-15) | 57,749 | 405 (probe 2.5e-15) |
| DGEMM native, 8000 | 16,473 (probe 3.0e-15) | 58,464 | 414 (probe 3.0e-15) |
| DGEMM native, 16000 | 16,043 (probe 4.3e-15) | 57,118 |  |
| DGEMM emulated (eager), 1000 | 578 (probe 1.6e-16) | 2,754 | 532 (probe 1.6e-16) |
| DGEMM emulated (eager), 2000 | 2,096 (probe 1.8e-16) | 8,727 | 1,500 (probe 1.8e-16) |
| DGEMM emulated (eager), 4000 | 4,343 (probe 1.7e-16) | 15,899 | 1,984 (probe 1.7e-16) |
| DGEMM emulated (eager), 8000 | 5,536 (probe 1.9e-16) | 17,531 | 2,045 (probe 1.9e-16) |
| DGEMM emulated (eager), 16000 | 6,294 (probe 2.5e-16) | 19,867 |  |
| DGEMM, strategy performant, 1000 | 13,247 (probe 7.3e-16) | 37,184 | 414 (probe 4.2e-16) |
| DGEMM, strategy performant, 2000 | 16,930 (probe 1.5e-15) | 54,925 | 1,536 (probe 5.0e-16) |
| DGEMM, strategy performant, 4000 | 17,290 (probe 2.5e-15) | 57,727 | 1,962 (probe 1.2e-15) |
| DGEMM, strategy performant, 8000 | 16,475 (probe 3.0e-15) | 59,239 | 1,890 (probe 7.3e-16) |
| DGEMM, strategy performant, 16000 | 16,102 (probe 4.3e-15) | 55,767 |  |
| SGEMM, 1000 | 14,596 | 32,266 | 11,066 |
| SGEMM, 2000 | 17,026 | 45,278 | 14,723 |
| SGEMM, 4000 | 17,360 | 48,997 | 14,924 |
| SGEMM, 8000 | 18,583 | 47,991 | 11,233 |
| SGEMM, 16000 | 18,120 | 51,996 |  |
| INT8 GemmEx (G multiply-adds x 2 per s), 1000 | status 15 | 44,752 | status 15 |
| INT8 GemmEx (G multiply-adds x 2 per s), 2000 | status 15 | 112,060 | status 15 |
| INT8 GemmEx (G multiply-adds x 2 per s), 4000 | 63,374 | 127,990 | 40,006 |
| INT8 GemmEx (G multiply-adds x 2 per s), 8000 | 61,786 | 132,540 | 17,307 |
| INT8 GemmEx (G multiply-adds x 2 per s), 16000 | 61,565 | 135,110 |  |

Relative difference of sum|C| between emulated (eager) and native DGEMM:

| n | A100 | H100 | L4 |
| --- | --- | --- | --- |
| 1000 | 0.00e+00 |  | 2.21e-16 |
| 2000 | 1.57e-16 |  | 0.00e+00 |
| 4000 | 0.00e+00 |  | 0.00e+00 |
| 8000 | 0.00e+00 |  | 0.00e+00 |
| 16000 | 0.00e+00 |  |  |

Hosts:

- `a100_p1.log`: GPU NVIDIA A100 80GB PCIe, 620.70.10, 81920 MiB ; CPU Model name: unknown | nproc 8 | cpu.max ; WALL 134.3 rc 0
- `a100_p2.log`: GPU NVIDIA A100-SXM4-80GB, 620.70.10, 81920 MiB ; CPU nproc 8 ; WALL 88.0 rc 0
- `a100_p3.log`: GPU NVIDIA A100-SXM4-80GB, 620.70.10, 81920 MiB ; CPU nproc 8 | model name	: unknown | cpu MHz		: 2200.186 ; FLAGS fma avx2 avx512f ; WALL 115.1 rc 0
- `a100_p4.log`: GPU NVIDIA A100 80GB PCIe, 620.70.10, 81920 MiB ; CPU nproc 8 | model name	: unknown | cpu MHz		: 3094.984 ; WALL 33.2 rc 0
- `h100_full.log`: GPU NVIDIA H100 80GB HBM3, 620.70.10, 81559 MiB ; CPU nproc 8 | model name	: unknown | cpu MHz		: 2000.000 ; FLAGS fma avx2 avx512f ; WALL 207.1 rc 0
- `l4_full.log`: GPU NVIDIA L4, 620.70.10, 23034 MiB ; CPU nproc 8 | model name	: unknown | cpu MHz		: 2200.076 ; FLAGS fma avx2 avx512f ; WALL 295.3 rc 0
