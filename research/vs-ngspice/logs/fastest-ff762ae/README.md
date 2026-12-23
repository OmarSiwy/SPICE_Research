`default-two-jobs-openmp-void.txt`: the first two jobs of `fastest.py`, the core as it runs by default at ff762ae, on two
runners with an Intel Xeon 6975P-C, 23 December 2026. Every column named OpenMP is void: `runner.sh` built that ngspice without
optimisation (CFLAGS set but empty). So is every gain on two cores, whose fastest ngspice was then a serial one. The serial
columns, the gains on one core and the core's own times on one and two cores stand.
