| Case | ngspice 16t: fastest; median, ms | Low: ms (ratio) | Low without replay | High: ms (ratio) | Largest terms at low |
|---|---|---|---|---|---|
| `op_chain_100` | 1.98; 2.12 | 0.7 (2.8) | same | 0.323 (6.5) | evaluate 0.24, symbolic 0.209, fixed 0.0919 |
    low {'fixed': 0.092, 'symbolic': 0.209, 'evaluate': 0.24, 'schedule': 0.018, 'assemble': 0.014, 'solve': 0.037, 'rest': 0.091} 
    high {'fixed': 0.092, 'symbolic': 0.076, 'evaluate': 0.041, 'schedule': 0.018, 'assemble': 0.009, 'solve': 0.016, 'rest': 0.072}
| `op_chain_1k` | 31.2; 33.6 | 6.07 (5.1) | same | 2.13 (15.8) | symbolic 2.25, evaluate 2.16, rest 0.931 |
    low {'fixed': 0.156, 'symbolic': 2.253, 'evaluate': 2.155, 'schedule': 0.054, 'assemble': 0.129, 'solve': 0.395, 'rest': 0.931} 
    high {'fixed': 0.156, 'symbolic': 0.819, 'evaluate': 0.089, 'schedule': 0.054, 'assemble': 0.08, 'solve': 0.169, 'rest': 0.76}
| `op_chain_10k` | 955; 998 | 57.9 (16.5) | same | 19.2 (52.0) | symbolic 21.6, evaluate 21.6, rest 8.48 |
    low {'fixed': 0.858, 'symbolic': 21.596, 'evaluate': 21.553, 'schedule': 0.348, 'assemble': 1.541, 'solve': 3.527, 'rest': 8.482} 
    high {'fixed': 0.858, 'symbolic': 7.853, 'evaluate': 0.812, 'schedule': 0.348, 'assemble': 0.963, 'solve': 1.512, 'rest': 6.862}
| `tran_chain_100` | 28.4; 28.7 | 7.95 (3.6) | 11.1 (2.6) | 3.25 (8.8) | evaluate 2.75, rest 1.7, assemble 1.3 |
    low {'fixed': 0.134, 'symbolic': 0.21, 'evaluate': 2.755, 'op': 0.24, 'schedule': 0.03, 'assemble': 1.304, 'solve': 0.429, 'converge': 0.755, 'steps': 0.386, 'rest': 1.704, 'barriers': 0} 
    high {'fixed': 0.134, 'symbolic': 0.076, 'evaluate': 1.837, 'op': 0.041, 'schedule': 0.03, 'assemble': 0.141, 'solve': 0.33, 'converge': 0.252, 'steps': 0.129, 'rest': 0.284, 'barriers': 0}
| `tran_chain_1k` | 242; 247 | 44.6 (5.4) | 48.7 (5.0) | 12.4 (19.9) | rest 16.7, converge 7.24, evaluate 4.38 |
    low {'fixed': 0.351, 'symbolic': 2.181, 'evaluate': 4.378, 'op': 2.155, 'schedule': 0.214, 'assemble': 3.442, 'solve': 2.55, 'converge': 7.241, 'steps': 3.768, 'rest': 16.743, 'barriers': 1.59} 
    high {'fixed': 0.351, 'symbolic': 0.793, 'evaluate': 2.918, 'op': 0.089, 'schedule': 0.214, 'assemble': 0.177, 'solve': 1.961, 'converge': 0.603, 'steps': 0.921, 'rest': 2.791, 'barriers': 1.59}
| `tran_chain_10k` | 3e+03; 4.01e+03 | 476 (6.3) | 517 (5.8) | 99.7 (40.2) | rest 173, converge 73.7, assemble 61.1 |
    low {'fixed': 4.866, 'symbolic': 24.523, 'evaluate': 34.505, 'op': 21.553, 'schedule': 2.539, 'assemble': 61.112, 'solve': 27.489, 'converge': 73.655, 'steps': 51.609, 'rest': 172.993, 'barriers': 1.59} 
    high {'fixed': 4.866, 'symbolic': 8.917, 'evaluate': 10.47, 'op': 0.812, 'schedule': 2.539, 'assemble': 1.767, 'solve': 21.145, 'converge': 6.138, 'steps': 12.615, 'rest': 28.832, 'barriers': 1.59}
| `tran_post_200` | 83.8; 93.6 | 20.6 (4.1) | 28.8 (2.9) | 7.7 (12.2) | steps 5.75, solve 3.69, assemble 3.43 |
    low {'fixed': 0.409, 'symbolic': 0.656, 'evaluate': 1.3, 'op': 0.479, 'schedule': 0.089, 'assemble': 3.433, 'solve': 3.688, 'converge': 1.412, 'steps': 5.754, 'rest': 3.399, 'barriers': 0} 
    high {'fixed': 0.409, 'symbolic': 0.239, 'evaluate': 0.867, 'op': 0.073, 'schedule': 0.089, 'assemble': 0.228, 'solve': 2.837, 'converge': 0.471, 'steps': 1.918, 'rest': 0.566, 'barriers': 0}
| `tran_post_2k` | 1.1e+03; 1.56e+03 | 184 (6.0) | 193 (5.7) | 72.2 (21.6) | steps 54.2, solve 53.8, rest 33.6 |
    low {'fixed': 3.353, 'symbolic': 6.26, 'evaluate': 3.738, 'op': 4.311, 'schedule': 0.981, 'assemble': 8.852, 'solve': 53.836, 'converge': 13.603, 'steps': 54.168, 'rest': 33.642, 'barriers': 1.285} 
    high {'fixed': 3.353, 'symbolic': 2.276, 'evaluate': 2.492, 'op': 0.17, 'schedule': 0.981, 'assemble': 0.286, 'solve': 41.412, 'converge': 1.134, 'steps': 13.241, 'rest': 5.607, 'barriers': 1.285}
| `dc_sweep_64` | 10.1; 11.2 | 3.28 (3.1) | same | 1.57 (7.1) | evaluate 1.21, rest 0.83, schedule 0.506 |
    low {'fixed': 0.241, 'symbolic': 0.218, 'evaluate': 1.212, 'schedule': 0.506, 'assemble': 0.073, 'solve': 0.205, 'rest': 0.83} 
    high {'fixed': 0.241, 'symbolic': 0.079, 'evaluate': 0.426, 'schedule': 0.19, 'assemble': 0.046, 'solve': 0.128, 'rest': 0.465}
| `dc_sweep_1024` | 102; 103 | 32.8 (3.1) | same | 17.6 (5.9) | rest 13.1, schedule 8.61, solve 3.78 |
    low {'fixed': 2.807, 'symbolic': 0.218, 'evaluate': 2.515, 'schedule': 8.609, 'assemble': 1.789, 'solve': 3.776, 'rest': 13.082} 
    high {'fixed': 2.807, 'symbolic': 0.079, 'evaluate': 0.891, 'schedule': 3.228, 'assemble': 1.118, 'solve': 2.36, 'rest': 7.07}
| `ac_cs_1001` | 2.22; 2.27 | 0.58 (3.8) | same | 0.272 (8.4) | solve 0.16, rest 0.115, assemble 0.105 |
    low {'fixed': 0.068, 'symbolic': 0.017, 'evaluate': 0.039, 'schedule': 0.076, 'assemble': 0.105, 'solve': 0.16, 'rest': 0.115} 
    high {'fixed': 0.068, 'symbolic': 0.005, 'evaluate': 0.007, 'schedule': 0.076, 'assemble': 0.031, 'solve': 0.016, 'rest': 0.069}
| `ac_amp_100` | 24; 24.2 | 6.68 (3.6) | same | 2.97 (8.2) | rest 3.04, solve 1.09, assemble 1.08 |
    low {'fixed': 0.104, 'symbolic': 0.334, 'evaluate': 0.955, 'schedule': 0.08, 'assemble': 1.078, 'solve': 1.088, 'rest': 3.044} 
    high {'fixed': 0.104, 'symbolic': 0.1, 'evaluate': 0.159, 'schedule': 0.08, 'assemble': 0.539, 'solve': 0.157, 'rest': 1.827}
| `op_mesh_1k` | 173; 173 | 36.2 (4.8) | same | 9.49 (18.3) | symbolic 20.4, factor 7.6, waves 4.79 |
    low {'fixed': 0.544, 'symbolic': 20.4, 'waves': 4.787, 'evaluate': 0.092, 'factor': 7.6, 'solve': 0.48, 'assemble': 0.8, 'rest': 1.5} 
    high {'fixed': 0.544, 'symbolic': 6.12, 'waves': 0.1, 'evaluate': 0.069, 'factor': 1.313, 'solve': 0.36, 'assemble': 0.18, 'rest': 0.8}
