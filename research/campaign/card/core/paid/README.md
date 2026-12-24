# The paid run of the card's window: does it go into the core?

`card-window` (`../loop.zig`) holds its line on the RTX 3070. Whether its lines are worth having is a question of a datacenter card, and the estimate for one is wide: 0.21 to 0.44 s for `digital_pll_use` when the line was written, 0.26 to 0.47 since latency was measured (`../README.md` on `card-core`, section 6). One H100, one host, one log. **Nothing here starts by itself: the lead starts it with the owner present.**

## The line, written before the script and before any run

The CPU's side is the newest driver of `main` on the same host, at the best of 4, 8 and 16 workers. Its time on four cores is printed beside it, without a verdict, and so is the card against the CPU's least time: where the CPU's runs lie over 15% apart the host was shared, its median flatters the card, and that second number is the one to read. A time is the median of a process's runs after the first: the operating point and the transient, the driver's start outside and reported.

**First, the answers.** Every step of the CPU's window of the same width on all four circuits; on the two layouts and `logic_10k` no node over 1e-5 V from it; the same bytes on a second run. If one fails, the run says nothing for the core, whatever its times.

| | `digital_pll_use` and `caravel_clocking_use`, each | `logic_10k` and `sram_10k`, each |
|---|---|---|
| **It goes in** | at most **0.40** of the CPU's time | at most 1.00 of it |
| **It does not** | over **0.67** | not asked |
| Between | the owner decides, with both numbers | the planner would keep such a circuit on the CPU: reported, no verdict |

Why these: 0.40 is 2.5 times faster, the middle of the estimate against four cores. At over 0.67 a card that costs some ninety times a core buys less than half the time saved, and the RTX 3070 on the desk already gives 0.79.

## What only this run can say

| Question | Read from | What it changes |
|---|---|---|
| What do a launch in a graph and a wait cost? | `graph` | over 2 us a launch: merge kernels before anything else |
| How much of the time does not shrink? | time by kernel at widths 6, 12 and 16: the part that does not grow with the width | over half: shorter pieces and fewer phases, not fewer bytes |
| ns a transistor | the same | priced 0.8; over 1.6 the price of evaluation is wrong |
| Does launching ahead of the look pay? | `ahead=1` in turns | under 0.97 of the time on both layouts: it goes in, else it goes |

Pieces of 32 and 16 entries of a held row were tried on the RTX 3070 (1.002 and 1.024 of the time on one layout, 1.011 and 1.023 on the other), so they are not in the run: a paid run only verifies.

## Cost

One H100 with 16 cores and 32 GiB: $0.00147 a second by the higher of Modal's two price pages (modal.com/pricing, 23 December 2026). Expected some 3 minutes, $0.27; cut off at 7, $0.62. The image: 16 cores for up to 15 minutes without a card, $0.25. A quarter more where Modal charges for the region, as the first run's script reckoned: **at most about $1.10 in all, some $0.55 expected.**

## The dry run

`python3 run.py --dry out dry.txt` on the desk's RTX 3070 and Ryzen 9 3950X, from a clean clone of 53456f22, whose image took 8 to 15 minutes to build from empty caches: `dry-3070.txt`. All eight parts went through in under three minutes. Its times are void, for the machine was busy (DISTURBED). An earlier one that ran ALONE, with the same program but for a merge of `main`, read 0.818 on `digital_pll_use`, 0.617 on `caravel_clocking_use`, 1.337 on `logic_10k` and 1.204 on `sram_10k` against four cores: this card would not pass, which is why another is asked. The first run of a process took up to 1.9 s: a new machine compiles the transistor once.
