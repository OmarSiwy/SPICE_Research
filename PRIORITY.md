# Priority: what waits for cloud credit

Modal's limit was reached on 22 December 2026, about 13:17, after $17.77 of logged runs. Nothing starts there until the owner adds credit. Runs stand in the order in which they decide the most for a dollar; each is one command and stops itself. Costs are estimates.

**The first three, about $15, decide the design.** The six with a price: about $43.

| # | Run | Where | Cost | What it settles | Ready |
|---|---|---|---|---|---|
| 1 | **The first card run**: the parts of the loop that nobody has timed, and one whole loop | H100, A100, then each once more on another machine | $0.50, **at most $1.70** | Whether a card passes 50x on a layout, and how to build it. Table below | Yes: `modal run --detach research/campaign/card/first/first_run.py`, on `main`, once its branch `run/card-first` is green. Everything but the card itself was rehearsed |
| 2 | The matrix method, 1 to 32 cores | 2 hosts | $5 | Does a solve on busy logic fall under 20 us? First ratio to ngspice on one machine | Yes: `research/campaign/matrix/real_cores.sh`, on `main` |
| 3 | The window of time steps, 16 real cores | Intel and AMD | $9 | Does it ship? The line: 1.5x on 4 of 8 busy circuits | Yes: `research/window/real_cores.sh`, on `main`. Best after candidate A's pieces are in the core: with a held factor solved lane after lane the model shows no gain on 16 cores |
| 4 | Every case against ngspice's fastest build, solver and thread count | Intel and AMD | $16 | Where we stand today, 10,000-transistor circuits included | Script on `main`. Best after candidate A is in the core, so that it is paid for once |
| 5 | Candidate A (skipping, held factor, choice of solver) on 16 cores | Intel and AMD | not priced | How far 50x is on layouts and memory with many cores | Waits until its assembly and solve gain from a second core (branch `combined`). It replaces the gate-by-gate run: A beats that method on every large circuit |
| 6 | Smarter skipping beside the window | 2 x 16 cores | $0.60 | Is it worth having with many cores? The model says 1.0 to 1.1x | After 3 |
| 7 | The window on 32 real cores | one host | $11 | Does a wider window pay at 10,000 transistors? | Only if 3 passes |

**What run 1 decides, in the order it runs** (lines: `research/campaign/card/first/README.md`, committed before the run). Each part writes its result as it ends, so a run cut short still tells what came first.

| Part | Question | If it fails |
|---|---|---|
| Meetings inside one kernel | Does a meeting of all blocks cost at most 2 us? Launches are 134 of the 254 ms priced for `digital_pll_use` | The loop stays a chain of launches |
| Two layouts, one window of 12 steps each | Is a solve step at most 100 us, as priced (70 to 90)? Do patches still save 10%? | The price of a layout is wrong, and with it "a card passes 50x"; or patches are left out |
| Busy logic, one window | Is a step of the solve at most 100 us, and of the kept polynomial at most 45? | The 16 to 20 ms for 10,000 transistors is wrong |
| The transistor, as an anchor | Is this card as fast as in the last run, bit for bit? | Other times are not compared with prices |
| The whole loop of `logic_10k` | At most 80 ms, every step as on the CPU? (priced 21 to 27) | The parts do not add up |

Cost: four machines of at most 300 s, 2 x $0.44 and 2 x $0.31, and at most about $0.20 for making the image; about a minute or two of each is expected. No machine is rented to build. It replaces the old run 1 and carries its programs.

**After run 1 passes, not written yet, about $4 in all** (rows `paths` of `build/modal-wanted.tsv`, prices are guesses): C, small kernels in one program, $0.70 (are launches really 29% of the loop, and what do scattered reads cost); D, NVIDIA's own sparse solver as a yardstick, $0.75; B, batches of 8,192 small circuits and corners of a large one against 16 cores, $2.50.

Not on the list because nobody can rent it for us today: any AMD card. Our code compiles for one and has never run on one. All five programs of run 1 also compile for two AMD cards from the same source (gfx90a and gfx942, on a runner, 23 December).

## Before each run

1. The branch is pushed and its checks on GitHub are green.
2. The line that decides pass or fail is committed.
3. Both programs run in one container, interleaved, against ngspice's faster solver, named.
4. A cap on minutes is set. The cost is logged when it ends, and the owner hears the total.
5. Ask for the workspace's limit first, and stay under it.

## Decisions that wait for the owner

| Question | Until he answers |
|---|---|
| Match ngspice's accuracy at full speed, or spend some speed on being clearly more accurate? A tenth of the worst error costs 1.6 to 3.4 times the iterations on most small circuits | Match |
| **Asked on 23 Dec.** May transients of 500 transistors and more skip resting transistors by default? It needs the better solved point of each step to be saved, not ngspice's. Ten circuits of about 1,000 transistors: 7.9x ngspice instead of 5.5x on one core, 6.4x instead of 3.9x on two. Worst error against the truth 0.97 to 1.01 of ngspice's; along the waveform the two lie at most 5.6 mV apart in nine circuits of about 1,000 transistors; on that circuit each is 33 mV from the truth at worst. `published=linearised` gives ngspice's point and no skipping | Off: ngspice's point |
| May a CPU and a card differ in the last digits, both inside the accuracy limit? | Yes. On one machine every thread count gives the same bits |
| Stop Newton slightly early (1.1 to 1.4x less work)? It missed its line and reads close to an active patent | Off |
| Hold one factor for a whole time step (2.4x, modelled)? The matrix method gives the same without changing Newton | Off |
