| Case | Size | ngspice, ms | core 1 worker, ms | core 2 workers, ms | ngspice / core (1w, 2w) | Answers | Counts (ngspice / core) |
|---|---|---|---|---|---|---|---|
| `op_chain_100` | 100 M; 54 unknowns | 2.02 (1.96-2.90) | 2.21 (2.12-3.50) | 2.12 (2.09-2.18) | 0.92, 0.95 | 7.9e-15 V over 52 nodes | iterations 30 (plain Newton) / 2 (wave order, plain); ladder pinned 61 (gmin): differ |
| `op_chain_1k` | 1,000 M; 504 unknowns | 63.5 (57.0-66.6) | 20.9 (20.2-21.7) | 20.8 (19.9-22.9) | 3.03, 3.04 | 4.4e-16 V over 502 nodes | iterations 101 (gmin stepping) / 2 (wave order, plain); ladder pinned 106 (gmin): differ |
| `op_chain_10k` | 10,000 M; 5,004 unknowns | 2,422.7 (2,389.8-2,581.6) | 250.0 (244.5-266.3) | 231.5 (220.1-239.8) | 9.69, 10.47 | 4.4e-16 V over 5,002 nodes | iterations 412 (gmin stepping) / 2 (wave order, plain); ladder pinned 184 (gmin): differ |
| `tran_chain_100` | 100 M; 54 unknowns | 40.2 (38.8-42.0) | 75.1 (73.1-78.4) | 74.9 (72.8-80.0) | 0.54, 0.54 | 1.9e-11 V, same grid | points 232/232, rejected 0/0, iterations 589/589: same |
| `tran_chain_1k` | 1,000 M; 504 unknowns | 520.4 (510.9-527.1) | 773.2 (759.7-795.6) | 742.3 (711.2-775.0) | 0.67, 0.70 | 1.9e-11 V, same grid | points 232/232, rejected 0/0, iterations 589/589: same |
| `tran_chain_10k` | 10,000 M; 5,004 unknowns | 7,637.6 (6,877.4-7,907.9) | 9,657.9 (9,389.7-10,783.3) | 5,470.3 (5,238.7-7,995.2) | 0.79, 1.40 | 1.9e-11 V, same grid | points 232/232, rejected 0/0, iterations 589/589: same |
| `tran_post_200` | 200 M, 990 R; 1,094 unknowns | 121.0 (107.9-127.8) | 150.7 (148.0-154.3) | 156.8 (138.1-171.8) | 0.80, 0.77 | 7.8e-12 V, same grid | points 232/232, rejected 0/0, iterations 476/476: same |
| `tran_post_2k` | 2,000 M, 9,990 R; 10,994 unknowns | 2,307.7 (1,921.5-2,700.3) | 1,656.7 (1,547.7-1,818.9) | 1,343.5 (1,280.5-1,696.4) | 1.39, 1.72 | 7.8e-12 V, same grid | points 232/232, rejected 0/0, iterations 476/476: same |
| `dc_sweep_64` | 100 M; 54 unknowns | 14.6 (14.5-14.9) | 68.7 (67.4-71.3) | 61.3 (59.0-62.8) | 0.21, 0.24 | 1.5e-04 V, same grid | iterations 226 (warm, all points) / at most 128 a lane (cold): differ |
| `dc_sweep_1024` | 100 M; 54 unknowns | 134.3 (132.9-138.8) | 1,385.7 (1,379.9-1,400.1) | 856.1 (835.3-921.1) | 0.10, 0.16 | 3.7e-04 V, same grid | iterations 2141 (warm, all points) / at most 2048 a lane (cold): differ |
| `ac_cs_1001` | 1 M, 1 R; 5 unknowns | 0.88 (0.82-1.36) | 0.40 (0.36-0.54) | 0.55 (0.48-0.67) | 2.17, 1.60 | 5.6e-12 rel. over 1,001 f | OP iterations 5 / AC none: n/a |
| `ac_amp_100` | 100 M, 100 R; 104 unknowns | 17.9 (17.7-19.4) | 24.5 (24.0-26.5) | 15.4 (14.9-20.0) | 0.73, 1.17 | 4.5e-08 rel. over 1,001 f | OP iterations 6 / AC none: n/a |
| `op_mesh_1k` | 1,152 M, 4,416 R; 3,940 unknowns | 183.2 (172.2-190.9) | 681.2 (656.1-690.0) | 661.9 (641.0-679.6) | 0.27, 0.28 | 2.3e-13 V over 3,937 nodes | iterations 26 (plain Newton) / 50 (wave order, plain); ladder pinned 40 (plain): differ |

| Case | Evaluations per transistor (ngspice / core) | ns per evaluation (ngspice C BSIM4 with its stamps / core VerA BSIM4, evaluate region) | Core's evaluate share of its run |
|---|---|---|---|
| `op_chain_100` | 31 / 9 | 468 / 1,546 | 49% |
| `op_chain_1k` | 102 / 9 | 466 / 1,550 | 71% |
| `op_chain_10k` | 413 / 9 | 512 / 1,753 | 65% |
| `tran_chain_100` | 619 / 831 | 569 / 864 | 86% |
| `tran_chain_1k` | 690 / 831 | 650 / 787 | 87% |
| `tran_chain_10k` | 1,001 / 831 | 601 / 935 | 81% |
| `tran_post_200` | 525 / 718 | 598 / 722 | 71% |
| `tran_post_2k` | 778 / 718 | 624 / 833 | 70% |
| `dc_sweep_64` | 226 / 579 | 580 / 1,072 | 91% |
| `dc_sweep_1024` | 2,141 / 9,339 | 577 / 1,250 | 85% |
| `ac_cs_1001` | 6 / 9 | 4,000 / 4,891 | 12% |
| `ac_amp_100` | 7 / 10 | 499 / 1,016 | 4% |
| `op_mesh_1k` | 27 / 52 | 552 / 1,164 | 10% |

| Case | ngspice ns per BSIM4 load, dc; tran | core ns per evaluation, plan; ladder pinned | Time loop: ngspice ms, core 1w; 2w ms, ratio 1w; 2w | Outside the model: ngspice; core 1w ms |
|---|---|---|---|---|
| `op_chain_100` | 468; - | 1,546; 951 | - | - |
| `op_chain_1k` | 466; - | 1,550; 969 | - | - |
| `op_chain_10k` | 512; - | 1,753; 1,155 | - | - |
| `tran_chain_100` | 426; 577 | 864 | 38.1, 73.8; 73.5, 0.52; 0.52 | 4; 3 |
| `tran_chain_1k` | 547; 668 | 787 | 456.0, 757.6; 727.3, 0.60; 0.63 | 63; 111 |
| `tran_chain_10k` | 506; 667 | 935 | 5,126.8, 9,481.6; 5,370.4, 0.54; 0.95 | 1,200; 1,798 |
| `tran_post_200` | 459; 612 | 722 | 110.7, 147.3; 153.3, 0.75; 0.72 | 52; 45 |
| `tran_post_2k` | 513; 695 | 833 | 1,499.2, 1,622.2; 1,315.6, 0.92; 1.14 | 838; 441 |
| `dc_sweep_64` | 580; - | 1,072; 1,050 | - | - |
| `dc_sweep_1024` | 577; - | 1,250 | - | - |
| `ac_cs_1001` | 4,000; - | 4,891 | - | - |
| `ac_amp_100` | 499; - | 1,016 | - | - |
| `op_mesh_1k` | 552; - | 1,164; 1,154 | - | - |

| Case | Row | Time, ms | Against ngspice | Counts |
|---|---|---|---|---|
| `op_chain_100` | core, ladder pinned (ngspice's algorithm), 1 worker | 7.23 (7.20-9.53) | 0.28 | iterations 61 |
| `op_chain_100` | core, development path (model library), 1 worker | 2.15 (2.07-3.45) | 0.94 | iterations 2 |
| `op_chain_100` | ngspice through OSDI (the same .va) | 55.3 (51.4-56.8) | 0.037 | iterations 155, completed; {'max_volts': 7.8755134521281e-15} |
| `op_chain_1k` | core, ladder pinned (ngspice's algorithm), 1 worker | 123.9 (117.9-126.0) | 0.51 | iterations 106 |
| `op_chain_1k` | core, development path (model library), 1 worker | 20.6 (19.9-20.8) | 3.08 | iterations 2 |
| `op_chain_1k` | ngspice through OSDI (the same .va) | 1,505.2 (1,365.6-1,521.0) | 0.042 | iterations 600, completed; {'max_volts': 1.3132772598354969e+39} |
| `op_chain_10k` | core, ladder pinned (ngspice's algorithm), 1 worker | 2,728.7 (2,551.6-2,816.2) | 0.89 | iterations 184 |
| `tran_chain_100` | ngspice through OSDI (the same .va) | 145.9 (144.2-157.1) | 0.276 | iterations 1266, aborted: doAnalyses: TRAN:  Timestep too small; initial timepoint: cause unrecorded.; {'points_builtin': 232, 'points_osdi': 1} |
| `tran_chain_1k` | core, development path (model library), 1 worker | 770.8 (760.7-816.1) | 0.68 | iterations 589 |
| `op_mesh_1k` | core, ladder pinned (ngspice's algorithm), 1 worker | 483.4 (477.7-500.0) | 0.38 | iterations 40 |
| `op_mesh_1k` | core, linear_torn_krylov pinned, 1 worker | 764.5 (739.6-782.0) | 0.24 | iterations 48 |
| `op_mesh_1k` | core, ordering_nested_dissection pinned, 1 worker | 1,165.4 (1,130.5-1,192.7) | 0.16 | iterations 48 |

- `op_chain_100`: load 0.06 0.37 0.62 before, 0.06 0.37 0.62 after; 7 runs; ngspice parse 2.21 (2.17-3.03) ms, core parse 0.03 (0.03-0.03) ms, core build 0.09 (0.09-0.62) ms; process walls ngspice 6.87 (6.51-21.08), core 4.03 (3.92-6.05) ms; bitwise 1 = 2 workers: True
- `op_chain_1k`: load 0.06 0.37 0.62 before, 0.27 0.40 0.63 after; 7 runs; ngspice parse 19.9 (19.4-21.0) ms, core parse 0.16 (0.15-0.16) ms, core build 0.13 (0.12-0.19) ms; process walls ngspice 79.3 (72.4-83.1), core 23.5 (22.5-24.3) ms; bitwise 1 = 2 workers: True
- `op_chain_10k`: load 1.14 0.97 0.77 before, 1.07 0.98 0.79 after; 7 runs; ngspice parse 208.2 (205.3-222.7) ms, core parse 1.60 (1.56-1.79) ms, core build 0.59 (0.55-0.64) ms; process walls ngspice 2,556.2 (2,521.9-2,714.3), core 257.9 (252.0-274.4) ms; bitwise 1 = 2 workers: True
- `tran_chain_100`: load 0.27 0.40 0.63 before, 0.27 0.40 0.63 after; 7 runs; ngspice parse 2.26 (2.20-5.05) ms, core parse 0.03 (0.03-0.04) ms, core build 0.09 (0.08-0.11) ms; process walls ngspice 45.7 (43.9-47.4), core 77.0 (75.1-80.6) ms; bitwise 1 = 2 workers: True
- `tran_chain_1k`: load 1.20 0.97 0.77 before, 1.14 0.97 0.77 after; 7 runs; ngspice parse 20.0 (19.9-20.3) ms, core parse 0.16 (0.15-0.20) ms, core build 0.12 (0.12-0.15) ms; process walls ngspice 537.0 (527.6-544.0), core 776.2 (762.8-798.9) ms; bitwise 1 = 2 workers: True
- `tran_chain_10k`: load 1.17 1.04 0.83 before, 1.15 1.09 0.90 after; 7 runs; ngspice parse 208.1 (204.1-232.4) ms, core parse 1.49 (1.46-1.52) ms, core build 0.54 (0.51-0.59) ms; process walls ngspice 7,769.9 (7,010.3-8,042.6), core 9,665.9 (9,399.9-10,792.1) ms; bitwise 1 = 2 workers: True
- `tran_post_200`: load 1.07 0.98 0.79 before, 1.06 0.98 0.79 after; 7 runs; ngspice parse 11.1 (10.8-11.9) ms, core parse 0.33 (0.32-0.36) ms, core build 0.12 (0.11-0.17) ms; process walls ngspice 134.7 (120.4-141.2), core 153.9 (150.8-157.3) ms; bitwise 1 = 2 workers: True
- `tran_post_2k`: load 1.15 1.01 0.81 before, 1.17 1.04 0.83 after; 7 runs; ngspice parse 124.7 (123.0-205.5) ms, core parse 3.64 (3.49-3.72) ms, core build 0.54 (0.43-0.58) ms; process walls ngspice 2,414.5 (2,030.5-2,860.8), core 1,666.0 (1,556.3-1,828.4) ms; bitwise 1 = 2 workers: True
- `dc_sweep_64`: load 1.06 0.98 0.79 before, 1.06 0.98 0.79 after; 7 runs; ngspice parse 2.31 (2.23-2.64) ms, core parse 0.03 (0.03-0.03) ms, core build 0.08 (0.08-0.10) ms; process walls ngspice 19.8 (19.5-20.0), core 71.1 (70.0-74.0) ms; bitwise 1 = 2 workers: True
- `dc_sweep_1024`: load 1.06 0.98 0.79 before, 1.19 1.01 0.81 after; 7 runs; ngspice parse 2.26 (2.23-2.43) ms, core parse 0.03 (0.03-0.03) ms, core build 0.09 (0.08-0.09) ms; process walls ngspice 140.8 (139.6-145.1), core 1,391.0 (1,385.7-1,406.0) ms; bitwise 1 = 2 workers: True
- `ac_cs_1001`: load 1.19 1.01 0.81 before, 1.19 1.01 0.81 after; 7 runs; ngspice parse 0.34 (0.29-0.51) ms, core parse 0.01 (0.01-0.01) ms, core build 0.04 (0.04-0.07) ms; process walls ngspice 5.41 (5.11-7.37), core 2.25 (2.06-2.46) ms; bitwise 1 = 2 workers: True
- `ac_amp_100`: load 1.19 1.01 0.81 before, 1.19 1.01 0.81 after; 7 runs; ngspice parse 2.78 (2.73-2.95) ms, core parse 0.06 (0.06-0.14) ms, core build 0.09 (0.09-0.12) ms; process walls ngspice 25.5 (25.3-27.4), core 27.8 (27.2-30.1) ms; bitwise 1 = 2 workers: True
- `op_mesh_1k`: load 0.03 0.25 0.54 before, 0.41 0.32 0.56 after; 7 runs; ngspice parse 62.3 (58.7-67.6) ms, core parse 1.44 (1.31-1.60) ms, core build 0.25 (0.20-0.78) ms; process walls ngspice 238.0 (221.0-248.0), core 686.1 (661.1-694.9) ms; bitwise 1 = 2 workers: True
