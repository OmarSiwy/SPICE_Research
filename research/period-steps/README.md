# A period with edges, 1 January 2027 (docs/DECISIONS.md P36)

What `.pss` was judged with before and after it took a transient's steps.

| File | What it does |
|---|---|
| `battery.py` | thirty-four circuits that people ask a period of |
| `judge.py` | one run of a program, a wave's mean and first harmonic, and each circuit's truth: its own transient, settled, kept under `truth/` |
| `careful.py` | that truth once more at `reltol=1e-5`, `trtol=1` and 4,000 steps a period, taken in its place where it is there |
| `counts.py` | ten circuits with edges at 16 counts of steps, 160 searches |
| `fresh.py` | sixteen circuits drawn after the method stood |
| `pacs.py` | `.pac` at 1 Hz beside the slope of two settled transients |
| `shift.py` | the same circuit with every source 0.37 of a period later |
| `steps.py` | several programs side by side on the runs of `counts.py`, `battery.py` and `fresh.py`: error, points, what was told, instructions |
| `cost.py` | instructions of a `.pss` of 256 steps, less those of an `.op` |

Each wants in its environment `MINE`, a folder for its runs; `BASE`, the program that makes the truths and that is compared with; `R`, a command that a program is started through (`env` will do); for `counts.py` `W`, under which `bin/batch-161` lies, the program before P33; for `cost.py` `PERF`. Then `python3 counts.py <program> <label>`, `python3 fresh.py <label>=<program>...`, `python3 pacs.py <label>=<program>...`, `python3 cost.py <program> <label>`, `python3 shift.py <program> <label>`, `python3 steps.py <name>=<program>...`. With `REUSE=1` the runs of a label are judged again and not made again.

What was learnt about judging: over unlike steps a harmonic is summed with the mean taken out first. Of 4.5 V beside a ripple of 28 mV the sum over 2,900 points made 3% of a ripple that was not there. And a wave by points (`pwl`) runs once in a transient and once in every period of a `.pss`, so a transient is no judge of it.
