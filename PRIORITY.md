# Priority: what waits for cloud credit

Modal's limit was reached on 22 December 2026, about 13:17, after $17.77 of logged runs. Nothing starts there until the owner adds credit. Runs stand in the order in which they decide the most for a dollar; each is one command and stops itself. Costs are estimates.

**The first three, about $15, decide the design.** The six with a price: about $43.

| # | Run | Where | Cost | What it settles | Ready |
|---|---|---|---|---|---|
| 1 | The whole time loop of busy logic, 10,000 transistors, on real cards, twice each | 1 CPU host to compile, then H100 and A100 | $0.85, at most $2.67; allow one repeat | Is 23 to 27 ms real? Pass: at most 80 ms on the H100, at most 100 us a solve, every step as on the CPU, voltages within 0.01 mV | Yes: `modal run --detach research/campaign/card/kernel/modal_cards.py`, branch `c-card`. Compiles for a card; the launch script itself is untested |
| 2 | The matrix method, 1 to 32 cores | 2 hosts | $5 | Does a solve on busy logic fall under 20 us? First ratio to ngspice on one machine | Yes: `research/campaign/matrix/real_cores.sh`, branch `c-matrix` |
| 3 | The window of time steps, 16 real cores | Intel and AMD | $9 | Does it ship? The line: 1.5x on 4 of 8 busy circuits | Yes: `research/window/real_cores.sh`, branch `window` |
| 4 | Every case against ngspice's fastest build, solver and thread count | Intel and AMD | $16 | Where we stand today, 10,000-transistor circuits included | Script written; waits for the branch `kernel-rows` |
| 5 | Gate by gate on 16 cores | one host | not priced | Can 2.1 s on one core fall under 0.14 s? | Waits for the tuned version and its one-core time |
| 6 | Smarter skipping beside the window | 2 x 16 cores | $0.60 | Is it worth having with many cores? The model says 1.0 to 1.1x | After 3 |
| 7 | The window on 32 real cores | one host | $11 | Does a wider window pay at 10,000 transistors? | Only if 3 passes |

**Rides along in run 1, no run of its own:** the kept polynomial's sweep, the first thing to time after the plain solve. `cards.sh` builds `research/campaign/paths/kernel/sweep.cu` and runs it on the same three windows of `logic_10k`, seconds a card, inside the same cap of 4 minutes a card and $2.67 in all; `judge.py` prints its line. Pass at width 32: a product in f32 costs at most two thirds of an application of the plain solve on that card, and at most 45 us on an H100 (priced: 29 against 66), and leaves at most 1.1 times the residual the host leaves. It decides whether the loop's 21.5 ms can become about 16 (branch `c-paths`; checked on a processor in f32 and f64, compiled for a card only where this batch's report says so).

Not on the list because nobody can rent it for us today: any AMD card. Our code compiles for one and has never run on one.

## Before each run

1. The branch is pushed and its checks on GitHub are green.
2. The line that decides pass or fail is committed.
3. Both programs run in one container, interleaved, against ngspice's faster solver, named.
4. A cap on minutes is set. The cost is logged when it ends, and the owner hears the total.
5. Ask for the workspace's limit first, and stay under it.

## Decisions that wait for the owner

| Question | Until he answers |
|---|---|
| Match ngspice's accuracy at full speed, or spend some speed on being clearly more accurate? | Match |
| May a CPU and a card differ in the last digits, both inside the accuracy limit? | Yes. On one machine every thread count gives the same bits |
| Stop Newton slightly early (1.1 to 1.4x less work)? It missed its line and reads close to an active patent | Off |
| Hold one factor for a whole time step (2.4x, modelled)? The matrix method gives the same without changing Newton | Off |
