# Sizing a two-stage Miller op-amp: the raw loop and the best size there is

What somebody does who sizes an amplifier with a simulator: five sizes, three wishes that pull against each other, two conditions. Here are the
circuit, the score, the loop over every combination in our program and in ngspice 47, and the best size, found without an optimizer. The optimize
call reads `optimize.cir` and has to reach a **score of 0.12795**. 27 December 2026, commit bd40fd90 of `main`; on a shared machine, so **every time
here is rough**.

## The circuit (`opamp.cir`)

A p-type input pair (m1, m2) on an n-type mirror (m3, m4), a common-source second stage (m6), a Miller capacitor with a resistor in series, 5 pF of
load, one supply of 1.8 V. The transistors are BSIM4 4.8 (level 54), with cards of our own in round numbers for a generic 0.18 um process: no
foundry's, no licence. A coil of 1 GH closes the loop at rest and a capacitor of 1 F holds the inverting input still for every signal, so the output
rests at the input's 0.7 V and is not loaded.

| Size | Range | Why this range |
|---|---|---|
| `w1`, width of the input pair | 10u to 400u | below, noise and gain are poor; above, the pair is in weak inversion and gives only capacitance |
| `l1`, length of the first stage (m1 to m4) | 0.18u to 2u | the shortest the cards are meant for; at 2 um the mirror's own pole costs the phase |
| `w6`, width of the second stage's driver | 5u to 200u | sets the second stage's current as well: m7 is tied to it, 2 w6 |
| `cc`, Miller capacitor | 0.25p to 5p | from the transistors' own capacitances to the load's |
| `ibias` | 2u to 50u | the supply takes ibias (3 + w6/5u), so 300 uA is passed well inside |

Tied: tail 2 ibias; second stage ibias w6/5u; the resistor 1/(15 times that current), about 1/gm6.

## The score

The sum over the measures of (weight (goal - result) / goal)^2, HSPICE's and ESpice's; a goal with `>` or `<` adds nothing while it holds.

| Measure | Goal | Weight | |
|---|---|---|---|
| gain at 10 Hz | > 80 dB | 4 | wish |
| unity-gain frequency | > 50 MHz | 1 | wish |
| input noise at 10 kHz | < 40 nV/rtHz | 1 | wish |
| phase margin | > 61 degrees | 20 | condition: at least 60 |
| supply current | < 295 uA | 20 | condition: at most 300 |

Each wish can be met alone, the three together cannot. A penalty gives way a little, so both goals of the conditions stand a notch inside them.
Saturation is checked and is not in the score: in 3,600 of the 100,000 sizes a transistor leaves it; at the best size the least room above vdsat is 0.27 V.

## The raw loop

`.op`, `.ac` (161 points), `.noise` (one point) and the measures at every combination, the values evenly spaced in the logarithm.

| | sizes | ours, seconds (of processor) | ngspice 47 |
|---|---|---|---|
| 5 values each, one core | 3,125 | 5.4 (4.7) | 15.3 (13.6) |
| 10 values each, ours on its own number of threads, ngspice as 8 processes | 100,000 | 30.5 (146) | 104 (406) |

So 1.5 ms of processor a size against 4.1: **2.8 times**. The walls of the second row do not compare, for the cores were not the same number.
ngspice's loop is `alter` in five nested loops. Four ways tried on 243 sizes, seconds of processor: an `op`, an `ac` and a `noise` 1.20; without the
`op`, whose answers the `ac` leaves in the transistors, **0.93**, used above; the sizes as parameters with `reset` 1.18; the KLU solver cannot be used, for
ngspice has no noise with it.

**The values agree.** At 3,125 sizes the median difference is 0 dB of gain, 9e-7 of bandwidth, 7e-8 of noise. The greatest are 0.0035 dB, 7e-4,
7e-4 and 0.007 degrees, all at one weak-inversion corner. One size there, run again, is ngspice's own tolerance: at `reltol=1e-6` it gives our
value to seven digits, and ours does not move. Both programs name the same three best of the 100,000.

## The best size

| | score | w1 | l1 | w6 | cc | ibias | gain | bandwidth | margin | noise | supply |
|---|---|---|---|---|---|---|---|---|---|---|---|
| best of the 100,000 | 0.20711 | 117u | 0.896u | 58.5u | 1.32p | 12.0u | 76.56 dB | 30.2 MHz | 61.6 | 45.7 nV | 222 uA |
| **the best there is** | **0.12795** | 115.3u | 0.951u | 55.2u | 1.446p | 17.2u | 76.35 dB | 36.1 MHz | 60.95 | 45.2 nV | 295.1 uA |

ngspice at the second row: 0.127953, ours 0.127953. All five sizes lie inside their ranges.

**One basin seen.** A grid of 7 values each has two sizes no worse than all their neighbours; finer grids from both end at 0.12795. Twenty damped
Gauss-Newton descents from random sizes all **stopped short**, at 0.132 to 0.288, both conditions on their bounds; finer grids from six of those places,
0.149 to 0.288, end at 0.12795 too. It is a valley, long, curved and flat along its floor: 1e-4 of score leaves the sizes 3% of room, 1e-3 up to 11%.
A finer grid along the axes stalls in it as well (at 0.12808); `sizing.py` lays its grids along the valley, `ibias` and `cc`
following the other three so that the two conditions stay where they are.

**The optimize call reaches it** (branch `optimize-call`, fe8e10af): 0.127948 in 347 runs from the deck's guess, and ngspice scores its sizes at
0.127948 too. Why the descents here stop short, as `optimize-call` found on its own search: a condition that holds has no slope in the score, so a
step does not see it, crosses it and is thrown back; and as the wishes cannot be met together, the floor of the valley is made by the measures' second
derivatives, which Gauss-Newton leaves out.

## The front

What a designer looks at: of the 28,315 sizes that keep the conditions, the 60 that no other beats in gain, noise and bandwidth at once (`front-10.tsv`).
The fastest for each gain asked:

| gain at least | bandwidth | noise | w1 | l1 | w6 | cc | ibias |
|---|---|---|---|---|---|---|---|
| 70 dB | 48.5 MHz | 94 nV/rtHz | 23u | 0.31u | 88u | 0.49p | 8.4u |
| 74 dB | 37.8 MHz | 65 | 52u | 0.52u | 133u | 0.49p | 5.8u |
| 76 dB | 32.0 MHz | 50 | 52u | 1.17u | 58u | 0.95p | 12u |
| 77 dB | 27.5 MHz | 44 | 78u | 1.17u | 88u | 0.95p | 8.4u |
| 78 dB | 21.1 MHz | 37 | 117u | 1.53u | 88u | 1.32p | 8.4u |
| 79 dB | 19.1 MHz | 34 | 117u | 2.0u | 58u | 1.84p | 12u |
| 80 dB | 12.6 MHz | 27 | 400u | 2.0u | 58u | 3.58p | 12u |

Gain and low noise go together (long and wide), and bandwidth pays for both. The grid is coarse: these rows draw 222 to 243 uA of the 300 allowed.

## Run it

`python3 sizing.py` prints its commands: `loop`, `ngspice`, `compare`, `truth`, `starts`, `spread`, `check`. `suite.py FOLDER` writes the decks of the
conformance suite and their values. Longer ones go through `busy.sh`.

## Faults of our reader met on the way, both silent

**Both are mended since `main` 7040abab, 27 December;** in the same look `vdb(a,b)`, `vm(a,b)` and `vp(a,b)` were found to take each node's part before the difference, and are right now.

- `step_param_named_as_a_source.cir`: `.step param ib` moves the source `ib` where there is one, and not the parameter. At one size
  it told a bandwidth of 59.8 MHz for 20.8, until the two had different names.
- `par_of_a_phase.cir`: in `.meas ac`, `par('vp(b)')`, `par('vm(b)')` and `par('vdb(b)')` all give the real part. Outside `par()` they are right.
