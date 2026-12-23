# Rest and step control on the layouts

What a time step costs beside evaluating, assembling and solving. The order named 35 ms of "rest" and 20 of step control that the core
spends over `a-timed` on `digital_pll` at af87d1b. Both are older than the kernels for the step's bound and the convergence test
(DECISIONS GA1), and `a-timed`'s own rest was -14 ms, its notes overlapping; so every region of today's main was measured first.

`regions.sh`, main 66e829c, a runner's Xeon 8573C, one worker, replay on, a cold run, ms (`logs/regions-main-66e829c.txt`):

| Region | `digital_pll`, 164 steps | `digital_pll_use`, 1,013 steps | `caravel_clocking` | `caravel_clocking_use` |
|---|---|---|---|---|
| step_control | 34.5 | 207.7 | 37.4 | 311.2 |
| commit_snapshot | 5.3 | 33.1 | 6.6 | 56.1 |
| output | 7.3 | 35.6 | 8.0 | 61.0 |
| converge | 1.2 | 7.8 | 1.3 | 11.2 |
| in no region | 6.8 | 8.5 | 7.5 | 10.2 |
| **sum** | **55** | **293** | **61** | **450** |
| whole run | 561 | 2,668 | 562 | 3,744 |

So at most 10 to 12% of a run can be won here, and none of it by a better convergence test.

**The line, committed before the first change.** One worker, replay on, the machine alone, medians of pairs against main 66e829c, on the
old decks and on the ones in use of both layouts:

1. the sum of the five rows above at most 0.55 of main's on every one of the four;
2. the whole run at least 1.04x as fast on `digital_pll_use` and `caravel_clocking_use`, and no testbed case slower than 1.03;
3. the bytes of every answer and every step as main's, in every case, at every worker count and width.
