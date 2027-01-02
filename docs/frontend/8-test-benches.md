# 8. Test benches

A test bench is a deck in four parts. Keep them in this order and anyone can read it:

1. **Numbers**: parameters for everything you may want to change.
2. **The circuit under test**: a subcircuit, or a file you include. It holds no sources.
3. **What drives it and what it drives**: supplies, inputs, loads.
4. **What to ask**: analyses, then measurements.

```spice
Inverter: delay, switching point, supply charge
.param vdd=1.2 load=10f

* the transistors
.model nch nmos level=54
.model pch pmos level=54 vth0=-0.4

* the circuit under test
.subckt inv in out vdd wn=0.4u
mn out in 0   0   nch w={wn}   l=0.1u
mp out in vdd vdd pch w={2*wn} l=0.1u
.ends

xdut in out vdd inv

* what drives it and what it drives
vsup vdd 0 {vdd}
vin  in  0 dc 0 pulse(0 {vdd} 0.1n 20p 20p 0.5n 1n)
cl   out 0 {load}

* what to ask
.dc vin 0 {vdd} 10m
.tran 5p 2n
.save v(in) v(out) i(vsup)

.meas dc   vm   when v(out)=v(in)
.meas tran tphl trig v(in) val={vdd/2} rise=1 targ v(out) val={vdd/2} fall=1
.meas tran tplh trig v(in) val={vdd/2} fall=1 targ v(out) val={vdd/2} rise=1
.meas tran tpd  param='(tphl+tplh)/2'
.meas tran q    integ i(vsup) from=0 to=1n
.end
```

```text
DC transfer characteristic: 121 points

Transient Analysis: 432 points

  Measurements for DC Analysis

vm                  =   4.86472e-01

  Measurements for Transient Analysis

tphl                =  3.895285e-11 targ=  1.489528e-10 trig=  1.100000e-10
tplh                =  5.018632e-11 targ=  6.801863e-10 trig=  6.300000e-10
tpd                 =  4.45696e-11
q                   =   -1.65943e-14 from=  0.00000e+00 to=  1.00000e-09
```

## Measuring

`.meas analysis name what ...`, where the analysis is `tran`, `ac`, `dc` or `noise`.

| What | Form |
|---|---|
| time between two events | `trig v(in) val=0.6 rise=1 targ v(out) val=0.6 fall=1` |
| when something happens | `when v(out)=0.6 rise=2`, `when v(a)=v(b)` |
| a value at a place | `find v(out) at=2n` |
| a value when something happens | `find v(out) when v(clk)=0.6 rise=3` |
| over a stretch | `avg`, `rms`, `min`, `max`, `pp`, `integ` with `v(out) [from=1n] [to=2n]` |
| where the extreme is | `min_at`, `max_at` |
| a slope | `deriv v(out) at=1n` |
| a formula of earlier results | `param='(tphl+tplh)/2'`, `param='max(tphl, tplh)'`, `param='(tpd < 50p) ? 1 : 0'` |
| a noise, in `.meas noise` | `find inoise_spectrum at=1k` in V/√Hz; over the whole band `find onoise_total`, in V |

- An event is `rise=`, `fall=` or `cross=` with a count, or `last`. `td=1n` ignores everything before 1 ns.
- A level, a time or a window may be an expression, and may name earlier measurements: `when vdb(out)='gain-3.01'`. Not a `param=`, though: those are worked out after all others, as in ngspice, so a level that names one finds nothing. Write its formula in its place.
- Every formula here is one of [the language](2-language.md#expressions), with its functions, its comparisons, `a ? b : c` and your own `.func`, and is worth what it is in a `.param`. A `param=` and a value compute once, with earlier measurements; a `par()` at every point, with `v()` and `i()`, and with `time` in a transient. Its powers are those of a source: `par('v(a)^3')` is below zero where `v(a)` is. A formula of a measurement that found nothing finds nothing either.
- The quantity is `v(node)`, `v(a,b)` for a difference, `i(source)`, or an expression: `par('v(a)*i(vsup)')`. In `ac` also `vm vdb vp vr vi`. In `noise` it is a column's name, as the table of results has it.
- A measurement that finds nothing, and every one of a run that gave no point, has no value: `Error: measure  tphl : out of interval` on the error output, and the others go on. Where the analysis itself ran the program ends with 0 all the same, so a script looks for `Error: measure`.

## Saving

By default a plot holds every node and every source's current. `.save v(out) i(vsup)` keeps only what you name, and a transient then holds nothing else in memory: of a large circuit every node at every step is gigabytes. `.probe v(b)` beside it keeps `v(b)` too; alone it changes nothing, for then everything is kept. `.print` and `.plot` are read and ignored: every plot goes to the file you name on the command line. Where a `.save` leaves out what such a card names, a warning says so.

**A long run.** From 16 MB of points on a transient puts them on the disk as it goes, beside the file you name with `out=` (without one, in the folder you are in), and holds a few megabytes of memory however long it runs: 10 million points of five nodes take 60 MB where the file has 560. The files there have no name and are gone with the program, also when it is stopped. While the answers are written the disk has the points twice. A twentieth of the disk, or 20 GB where that is less, is left to others.

- Before it starts a run that cannot fit is refused: `no room: at least 1000 million points of 7 columns, 56.0 GB, and 47.3 GB are free on the disk beside a twentieth of it or 20 GB for others ...`. Of one that may not, a warning says what it will take: `this takes some 112.0 GB of the disk, 56.0 of them for the file, and often 4 times as much`. What counts is the fewest points there can be: the length over the longest step.
- A run that comes to the end of the room on its way, on the disk and in memory, ends there by itself. Its points are kept and written, the warning says at what time, and the program ends with 1.
- Two programs that write long runs to one disk at once do not know of each other, and may together take what is left to others.
- What needs less: a longer step, a shorter run, a later start of what is printed (the third number of `.tran`: the points before it are let go), or a `.save`.
- `.dc`, `.ac`, `.noise`, `.sp` and the analyses of a period have all their points in memory until they are written, three times over and some of them five. How many they are their card says, so they are refused or warned of before they start; none ends by itself on its way.
- In memory too are the points of a transient that a `.trannoise` stands on, of one with a value inside a device among what is saved (`@m1[id]`), and of a circuit [run once for its equal parts](7-analyses.md#equal-parts). Those end by themselves where the memory does.

## Inside a transistor

`@name[value]` is a value the device's model works out for itself. Save it, and it is a column like any other:

```text
.save all @m1[id] @m1[gm] @m1[vth]
.op
.dc vg 0 1.2 0.01
```

- `all` keeps the nodes and currents beside them. Without it the plot holds only what you name.
- In a block, the device's name follows the path, with or without its letter in front as ngspice writes it: `@xb.mn[gm]` or `@m.xb.mn[gm]`.
- A BSIM4 transistor gives `id`, `gm`, `gds`, `gmbs`, `vth`, `vdsat`, `cgg`, `cgso` and `cgdo`. `id` and the slopes are positive in both types; drain and source are taken as they conduct.
- With `m=3` a current, a slope, a charge or a capacitance is that of all three together; a voltage is one device's.
- `.op`, `.dc` and `.tran` have them. A `.meas` can name one, saved or not: `.meas dc peak max @m1[gm]`.
- Ask for a value a model does not have and the run tells you the ones it does.

A sweep of the gate that gives `gm/id`, the number a transistor is sized by:

```text
gm over id
.model n nmos level=54 toxe=2n vth0=0.4 u0=0.045 rdsw=150
vd d 0 1
vg g 0 0
m1 d g 0 0 n w=2u l=0.1u
.dc vg 0.2 1.2 0.02
.save @m1[id] @m1[gm]
.meas dc current find @m1[id] at=0.6
.meas dc efficiency find par('@m1[gm]/@m1[id]') at=0.6
.end
```

## Stepping

`.step` repeats everything for each value. The plots carry the value in their names.

```text
.step param load list 5f 10f 20f
.step param vdd 1.0 1.4 0.1
.step dec param rf 1k 1meg 3
.step temp list -40 27 85
.step vsup 1.0 1.4 0.2
```

Several `.step` cards give every combination; the first changes slowest, and a later one may go by its value: `.step param w list {l*2} {l*4}` behind a step of `l`. Every card of the deck is worked out anew for each value, `.meas ... when v(out)={vdd/2}` too.

```spice
A divider with a load that steps and a resistor that warms
.param rload=1k
v1 in 0 1
r1 in out 1k tc1=1m
r2 out 0 {rload}
.step param rload list 1k 2k 4k
.dc temp 27 127 50
.meas dc hot find v(out) at=127
.end
```

```text
DC transfer characteristic (rload=1000): 3 points

DC transfer characteristic (rload=2000): 3 points

DC transfer characteristic (rload=4000): 3 points
(rload=1000)

  Measurements for DC Analysis

hot                 =  4.761905e-01
(rload=2000)

  Measurements for DC Analysis

hot                 =  6.451613e-01
(rload=4000)

  Measurements for DC Analysis

hot                 =  7.843137e-01
```

## Monte Carlo

No two transistors are alike, and no two chips. `.mc 200` builds the deck 200 times, each time with other random numbers, and tells how the results are spread. The numbers come from these functions, anywhere in an expression:

| | mean | spread |
|---|---|---|
| `agauss(m, a, s)` | `m` | normal, sigma `a/s` |
| `gauss(m, r, s)` | `m` | normal, sigma `m*r/s` |
| `aunif(m, a)`, `unif(m, r)` | `m` | even within `±a`, `±m*r` |
| `limit(m, a)` | `m` | `m+a` or `m-a` |

```spice
How far a filter's delay strays
.subckt res a b ohms=1k
r1 a b {ohms*agauss(1, 0.03, 1)}
.ends
v1 in 0 pulse(0 1 0 1p 1p 1 2)
x1 in mid res
x2 mid out res
c1 out 0 1n
.tran 10n 5u
.meas tran half when v(out)=0.5 rise=1
.mc 200
.end
```

```text
Monte Carlo: 200 runs
                           mean           sigma          least (run)            greatest (run)
  half                     1.389030e-6    2.980487e-8    1.297182e-6 (176)      1.450446e-6 (167)
```

- **Between two devices** (mismatch): draw inside the subcircuit, as here. Each call draws its own.
- **Between two chips** (process): draw in a `.param` of the deck. It is drawn once a run, and every device that uses it moves together.
- **With a kit,** switch its own statistics on: `.param mc_mm_switch=1` for mismatch and `mc_pr_switch=1` for process with SkyWater's, `sw_stat_mismatch=1` and `sw_stat_global=1` with GlobalFoundries', whose process moves in the corner `statistical` alone. Without them every run is the same, and a warning says so.
- **What is collected:** the operating point and every `.meas`, a row a run; `out=` writes the table. With no `.meas` on it, each waveform is kept, with `(mc=17)` in its name.
- **Threads:** the runs go side by side on all your cores, and the program says how many at a time; `threads=4` keeps it to four. The results are the same to the last bit on any number: 1,000 runs of 1,000 transistors at rest in about 35 seconds on 16 cores. So do the values of a `.step`. A warning that holds for every run is said once.
- **Memory:** as much as the runs that go at once, not as all of them: 33 MB for 10 runs and for 160 of a small circuit, some 80 kB a transistor and run with mismatch. Waves that a `.meas` has read are let go; without one, every run's are kept, on the disk where they are many.
- **To look at one run,** the worst perhaps: `.mc 1 first=176` is run 176 again, alone; they are counted from 0. `seed=2` is another set of numbers.
- **One chip without a table:** `.option seed=7` and no `.mc` draws every number once. It is run 0 of `.mc 1 seed=7`, with its waves.
- **How many?** A sigma from `n` runs is known to 1 in `√(2n)`: 13% from 30, 5% from 200, 2% from 1,000. The mean is known sooner. To say something of 1 chip in 1,000 you need several thousand. Two examples from checking this against ngspice:

  | SkyWater, sigma of | few runs | many runs |
  |---|---|---|
  | a small n-type's threshold, process | 3.04 mV from 2,000; ngspice 3.16 | 3.11 from 20,000; ngspice 3.13 from 10,000 |
  | a small n-type's current, mismatch | 280 nA from 1,000 of ngspice's | 269.4 from 20,000; ngspice 269.4 from 8,000 |

- **SkyWater's resistors** hardly move with `mc_pr_switch=1`: the kit writes the 3 to 5% of their sheets as a share of zero, `gauss(0, 0.035, 1)`, which is zero in ngspice too. Their mismatch works. For the spread between chips step the corners.

`.mc 200 0.05`, with a second number, lets every resistor, capacitor, coil and source of a deck stray by 5% of itself: a quick look, with no expressions.

`.mc 4000 levels=3` gives every normal number one of three values: its mean, in two runs of three, or 1.73 sigmas to either side. The mean and the sigma of a result are the same as with normal numbers, and a run with a kit takes some two thirds of the time, for equal transistors share their cards. **Its ends are not the same:** an output that two or three numbers decide has a few values alone, so do not read the least, the greatest or a yield from such a run.

### How far each thing strays, in one place

A `.variation` block says it beside the circuit, as in HSPICE, and the circuit keeps its plain numbers. Each row is drawn for by `.mc`, and by the cards of the [next section](#who-makes-the-spread):

```spice
An offset: two transistors at one current
.param avt=5m
.model nch nmos level=1 vto=0.5 kp=100u
i1 0 a 10u
i2 0 b 10u
m1 a a 0 0 nch w=1u l=1u
m2 b b 0 0 nch w=4u l=1u
e1 offset 0 a b 1
.variation
.local_variation
nmos nch vto='avt*1u/sqrt(w*l)'
.end_local_variation
.end_variation
.op
.save v(offset)
.mc 200
.end
```

```text
Monte Carlo: 200 runs
                           mean           sigma          least (run)            greatest (run)
  v(offset)                2.232547e-1    5.707133e-3    2.033470e-1 (1)        2.374446e-1 (101)
```

| Part of the block | A row | Drawn |
|---|---|---|
| `.local_variation` | `nmos nch vto=5m kp=2%`: the type, the name of the `.model`, what strays | once a device |
| `.global_variation` | the same | once for all devices of the model |
| `.element_variation`, inside either or alone | `r r=10%`, `c c=5%`, `l l=5%`, `v dc=3m`, `i dc=1%`: the letter of the elements | once an element |

- A number is one sigma of a normal spread; with `%` behind it, it is a share of the value. An expression in quotes may name the deck's parameters, which count with their nominal values, and the device's own `w`, `l` and `m`.
- What strays needs a value on the `.model`, for it strays about that.

## Who makes the spread

`.mc` says how far an output spreads, and not why. `.dcmatch v(out)` says both, and with far fewer runs:

```spice
Who makes the offset of a follower
.model n nmos level=1 vto=0.5 kp=200u lambda=0.1
.model p pmos level=1 vto=-0.5 kp=80u lambda=0.1
vdd vdd 0 1.8
vin in 0 1
ib vdd bias 20u
mb bias bias 0 0 n w=10u l=1u
mt tail bias 0 0 n w=20u l=1u
m1 d in tail 0 n w=10u l=0.5u
m2 out out tail 0 n w=10u l=0.5u
m3 d d vdd vdd p w=8u l=1u
m4 out d vdd vdd p w=8u l=1u
.variation
.local_variation
nmos n vto='5m*1u/sqrt(w*l)'
pmos p vto='5m*1u/sqrt(w*l)'
.end_local_variation
.end_variation
.dcmatch v(out)
.end
```

```text
DC Mismatch: 1 point
  total_3sigma             9.867330e-3
  m2@vto                   2.216055e-3
  m1@vto                   -2.216003e-3
  m4@vto                   7.132584e-4
  m3@vto                   -6.976558e-4
  mb@vto                   -1.783653e-5
  mt@vto                   1.269363e-5

.dcmatch v(out): 6 numbers drawn, 12 moves, 8 whole circuits
  mean                     1.000549e0
  sigma                    3.289110e-3 (known to 0.1%)
  -3 sigmas                9.906796e-1
  +3 sigmas                1.010417e0
  by                       per sigma      part
  m2@vto                   2.216055e-3    45.4%
  m1@vto                   -2.216003e-3   45.4%
  m4@vto                   7.132584e-4    4.7%
  m3@vto                   -6.976558e-4   4.5%
  mb@vto                   -1.783653e-5   0.0%
  mt@vto                   1.269363e-5    0.0%
```

The pair makes nine tenths of it and the mirror above the rest; the tail does nothing. Twenty thousand runs of an `.mc` of the same deck have a sigma of 3.30 mV.

Every number that the deck draws, by `agauss(...)` and the others or by a `.variation`, is first moved by itself, and the operating point solved for it: that gives its column, `m1@vto`, the volts by which the output moves for one sigma of it. Then some whole circuits are drawn and solved, and the sigma is read from them, so that an output which bends, jumps or stands at a supply has its right one too, where the columns alone would not say it.

- The plot `DC Mismatch` has `total_3sigma`, three times sigma, and then a column a cause, the largest first. Printed beside it are the mean, sigma with how well it is known, the output three sigmas out on either side, and the ten largest causes with their part of sigma squared.
- `.dcmatch v(a,b)` is of a difference, `i(v1)` of a source's current.
- `.dcsens v(out)` gives the columns alone, and is ready after the moves.
- `.acmatch v(out)` goes over the `.ac` of the deck. Its plot `AC Mismatch` has the sigmas of the size (`acm_mag`), of the phase in degrees (`acm_phase`), of the real and of the imaginary part (`acm_re`, `acm_im`), and a complex column a cause.
- `.meas dcmatch s find total_3sigma`, `.meas dcmatch a find m1@vto` and `.meas acmatch g find acm_mag at=1meg` read them.
- **With a kit,** switch its mismatch on as for `.mc`. A transistor of SkyWater's then draws three numbers or four: `x1@vth0`, `x1@toxe`, `x1@voff`.
- **What it costs:** two small runs a number, and 8 to 256 whole circuits. From some thousand transistors on `.mc` is the shorter way, and the program says so.
- **What it does not see:** a fall that happens in fewer than one circuit of a thousand. Nor does an `.mc` of that many runs.
- A deck that draws nothing has each source stray by 1 V or 1 A and each resistor by 1 ohm, and a warning says so.

## Letting the simulator find the sizes

Say which parameters may move and what the measurements should come to. The program looks for the values, and then every analysis of the deck runs with them.

```spice
Common-source amplifier: width and load for a gain of 14 dB up to 10 MHz
.param w=opt1(20u, 2u, 200u) rl=opt1(5k, 1k, 100k)
.model nch nmos level=1 vto=0.5 kp=200u lambda=0.1
vsup vdd 0 1.8
vin  g   0 dc 0.7 ac 1
rd   vdd d {rl}
m1   d g 0 0 nch w={w} l=1u
cl   d   0 1p

.ac dec 20 1k 10g sweep optimize=opt1 results=gain,bw,vn model=how
.noise v(d) vin dec 10 1k 1g
.model how opt itropt=30

.meas ac    gain find vdb(d) at=1k goal=14
.meas ac    bw   when vdb(d)='gain-3.01' fall=1 goal > 10meg
.meas noise vn   find inoise_spectrum at=1meg goal < 8n
.end
```

```text
Optimization (optimize=opt1): 53 runs in 4 generations
  completed: every goal is met

w                   =  2.456709e-5 from=  2.000000e-6 to=  2.000000e-4
rl                  =  4.733657e3 from=  1.000000e3 to=  1.000000e5
gain                =  1.400000e1 goal=  1.400000e1
bw                  =  3.518304e7 goal>  1.000000e7
vn                  =  3.581282e-9 goal<  8.000000e-9
```

Four things make a search:

- **What moves:** `.param w=opt1(guess, least, most)`, as the whole value of a parameter of the deck itself. All with one name, `opt1` here, are searched together; `optrange(...)` belongs to every name. A fourth number is how far beside a point its slope is taken (0: a thousandth of the value), a fifth a grid: `opt1(1u, 0.2u, 20u, 0, 5n)` tries multiples of 5 nm alone.
- **What is wanted:** `goal=2` on a `.meas`, `goal < 3` or `goal > 3` where one side is enough. `weight=5` makes a miss count five times. The score is the sum of (weight x (result - goal) / goal)² over the goals that are missed. For a goal of 0 say with `minval=` what size a miss is a share of.
- **Where:** `sweep optimize=opt1 results=a,b,c model=how` behind one `.dc`, `.ac` or `.tran`. The results may be of several analyses: at each point run those that a result is of, `.ac` and `.noise` here, and no others.
- **How long:** `.model how opt itropt=400 relin=1e-4 relout=1e-4`, or no `model=` for these values: with 12 and 22 sizes they end nearer to the goals than HSPICE's 20, 1e-3 and 1e-3, for 1.9 and 3.5 times the runs; type those where a rough answer will do. A search ends when a step moves the parameters by less than `relin`, or brings the score down by less than `relout` of itself, or after `itropt` generations.

**As much as possible, as little as possible:** ask for a little more than can be had. `goal > 80` on a gain that ends at 76 dB pulls all the way, and the weights say what it may cost the others. Give what must hold, a phase margin or a supply current, a weight of 20 and a goal a notch inside the limit.

**What it does.** First your guess and eight points a parameter, spread over the ranges; then steps downhill from the guess and from the best three, side by side. A point where the circuit has no answer, or a measurement finds nothing, is a bad point and no more. The guess itself has to be a circuit that can be built. All points of a generation run at once, each on a core, with the same result to the last bit on any number. Five sizes of a two-stage op-amp in BSIM4 against gain, bandwidth, noise, phase margin and supply current take some 350 runs, a third of a second on one core; a grid of ten values a size is 100,000 and ends further off.

**A limit instead of a best value:** `.model how opt method=bisection` finds where one result crosses its goal, the last value on the upper side (with `goal <` the lower), to `relin` of the range. `method=passfail` finds where a measurement still has a value at all: the shortest pulse a latch takes.

- `stopped at a limit` names the parameter that wanted to go further. Widen its range, or accept that the goal is out of reach.
- Under a `.step` there is one search a step, each with the step's values. A `.mc` scatters about the values found.

## An amplifier: gain, bandwidth, noise

```spice
Common-source amplifier: gain, bandwidth, noise
.model nch nmos level=1 vto=0.5 kp=200u lambda=0.1
vsup vdd 0 1.8
vin  g   0 dc 0.7 ac 1
rd   vdd d 10k
m1   d g 0 0 nch w=10u l=1u
cl   d   0 1p

.op
.tf v(d) vin
.ac dec 20 1k 10g
.noise v(d) vin dec 10 10 1g

.meas ac gain find vdb(d) at=1k
.meas ac bw   when vdb(d)='gain-3.01' fall=1
.end
```

```text
Operating Point: 1 point
  v(vdd)                   1.800000e0
  v(g)                     7.000000e-1
  v(d)                     1.346154e0
  i(vsup)                  -4.538462e-5
  i(vin)                   0.000000e0

Transfer Function: 1 point
  transfer_function        -4.363905e0
  output_impedance_at_v(d) 9.615385e3
  vin#input_impedance      inf

AC Analysis: 141 points

Noise Spectral Density Curves: 81 points

Integrated Noise: 1 point
  onoise_total             1.265200e-4
  inoise_total             1.799793e-4

  Measurements for AC Analysis

gain                =  1.279751e+01
bw                  =   1.65512e+07
```

Read it from the top. The operating point says the output rests at 1.35 V: room to swing. `.tf` gives the gain, -4.36, and the output resistance, 9.6 kilohm. `.ac` gives the same gain in decibels, 12.8, and `bw` is where it has fallen by 3 dB: a measurement may compute its level from an earlier one.

## Supply rejection

Drive the supply and leave the input at rest. The answer is the gain from the supply.

```spice
How much of the supply's ripple reaches the output
.model nch nmos level=1 vto=0.5 kp=200u lambda=0.1
vsup vdd 0 dc 1.8 ac 1
vin  g   0 0.7
rd   vdd d 10k
m1   d g 0 0 nch w=10u l=1u
cl   d   0 1p
.ac dec 10 1k 1g
.meas ac ripple_low  find vdb(d) at=1k
.meas ac ripple_high find vdb(d) at=100meg
.end
```

```text
AC Analysis: 61 points

  Measurements for AC Analysis

ripple_low          =  -3.406669e-01
ripple_high         =  -1.608098e+01
```

## A ring oscillator

It has an operating point, all nodes at half the supply, and leaves it by itself, as a real one does from its noise: a run begins a ten-trillionth of a volt beside that point. That takes it a while, some thirty of its time constants. `.ic` and `uic` push it off at once.

```spice
Ring oscillator of three inverters
.param vdd=1.2
.model nch nmos level=54
.model pch pmos level=54 vth0=-0.4
.subckt inv in out vdd
mn out in 0   0   nch w=0.4u l=0.1u
mp out in vdd vdd pch w=0.8u l=0.1u
cw out 0 2f
.ends
vsup vdd 0 {vdd}
x1 a b vdd inv
x2 b c vdd inv
x3 c a vdd inv
.ic v(a)=0 v(b)={vdd} v(c)=0
.tran 2p 2n uic
.meas tran period trig v(a) val={vdd/2} rise=5 targ v(a) val={vdd/2} rise=6
.meas tran freq   param='1/period'
.meas tran power  avg par('-1.2*i(vsup)') from=0.5n to=2n
.end
```

```text
Transient Analysis: 1012 points

  Measurements for Transient Analysis

period              =  2.493012e-10 targ=  1.273660e-09 trig=  1.024359e-09
freq                =  4.01121e+09
power               =  1.638516e-04 from=  5.000000e-10 to=  2.000000e-09
```

Measure the period late, here from the fifth edge to the sixth: the first ones still carry the start.

## A current mirror

```spice
Current mirror: output current against output voltage
.model nch nmos level=1 vto=0.5 kp=200u lambda=0.05
iref 0 g 100u
m1 g g 0 0 nch w=10u l=1u
m2 d g 0 0 nch w=20u l=1u
vd d 0 1
.dc vd 0 2 0.1
.meas dc iout find i(vd) at=1
.meas dc low  find i(vd) at=0.2
.end
```

```text
DC transfer characteristic: 21 points

  Measurements for DC Analysis

iout                =  -2.018259e-04
low                 =  -1.696899e-04
```

`iref 0 g` pushes 100 uA into `g`. The output takes 200 uA and a little more, because of `lambda`; at 0.2 V it is no longer saturated and gives less. The sign is that of a source that feeds the mirror.

## Ringing

```spice
Series RLC: overshoot and period
v1 in 0 pulse(0 1 0 1n 1n 1 2)
r1 in a 20
l1 a out 1u
c1 out 0 1n
.tran 1n 2u
.meas tran overshoot max v(out)
.meas tran ringing trig v(out) val=1 rise=1 targ v(out) val=1 rise=2
.end
```

```text
Transient Analysis: 2017 points

  Measurements for Transient Analysis

overshoot           =  1.350962e+00 at=  1.051009e-07
ringing             =  2.094481e-07 targ=  2.730394e-07 trig=  6.359133e-08
```

## Habits that save an evening

- Check the operating point first. An amplifier with its output at the rail has a gain of nothing.
- Give edges a real length. `pulse(0 1.2 0 0 0 ...)` gets edges of one print step, which is seldom what you mean.
- Put parameters on everything you may change, and let `vdd/2` follow `vdd`.
- When in doubt about accuracy, run again with `.option reltol=1e-5`. If the answer moves, the first was not good enough.
- Run an oscillator with a finer print step as well: no step is longer than that, and often none is shorter. A ring of eleven HEMTs has a period 0.9% short at 120 print steps a period, as in ngspice, and a finer print step mends it in both.
- Run `circuit-spice check` after an edit: it reads the deck and says what it does not understand without simulating.

Next: [when a deck is refused](9-refusals.md).
