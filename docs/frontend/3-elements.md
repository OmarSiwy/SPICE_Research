# 3. Elements

The first letter of a name chooses the element. `[x]` may be left out. `key=value` pairs come in any order after what is shown.

| Letter | Element | Card |
|---|---|---|
| `R` | resistor | `r1 a b 1k` |
| `C` | capacitor | `c1 a b 1p` |
| `L` | inductor | `l1 a b 1n` |
| `K` | coupled inductors | `k1 l1 l2 0.98` |
| `U` | a line of resistance and capacitance | `u1 a b 0 wire l=1m` |
| `T` | a line without loss | `t1 a 0 b 0 z0=50 td=1n` |
| `O`, `Y` | a line with loss | `o1 a 0 b 0 cable` |
| `V` | voltage source | `v1 plus minus 1.8` |
| `I` | current source | `i1 from to 1m` |
| `E` | voltage by a voltage | `e1 plus minus cplus cminus gain` |
| `G` | current by a voltage | `g1 from to cplus cminus siemens` |
| `F` | current by a current | `f1 from to vname gain` |
| `H` | voltage by a current | `h1 plus minus vname ohms` |
| `B` | voltage or current by a formula | `b1 plus minus v=2*v(a)^2` |
| `S` | switch, by a voltage | `s1 a b cplus cminus model [on]` |
| `W` | switch, by a current | `w1 a b vname model [on]` |
| `D` | diode | `d1 anode cathode model` |
| `Q` | bipolar transistor | `q1 collector base emitter [substrate] model` |
| `M` | MOS transistor | `m1 drain gate source bulk model w=1u l=0.1u` |
| `J` | JFET | `j1 drain gate source model` |
| `Z` | MESFET, HFET | `z1 drain gate source model` |
| `X` | a subcircuit | `x1 nodes... name` ([chapter 6](6-blocks.md)) |

`P` and `A` are refused by name: [chapter 9](9-refusals.md).

## R, C, L

```text
r1 a b 1k [tc1=0.001 tc2=1e-6] [m=2] [scale=1] [dtemp=0] [temp=27] [noisy=1]
r2 a b mymodel w=1u l=10u
r3 a b 5k ac=15k
c1 a b 1p
l1 a b 1n
```

The value at temperature T is `value * (1 + tc1 (T - 27) + tc2 (T - 27)^2)`. `m=2` is two of them side by side. With a `.model` of type `r`, a resistance comes from a sheet resistance and a size: `rsh * l / w`. A capacitor does the same with `cj` and `cjsw`. A resistor's model may give it 1/f noise too, `kf`, `af`, `ef`, `lf` and `wf`; its area is that of the `l=` and `w=` on the element, less `short` and `narrow` on both sides.

`tce=9` is `1.01^(9 (T - 27))` in the place of `tc1` and `tc2`. `noisy=0`, or `temp=-273.15` in its `.model`, gives a resistor that makes no thermal noise: a load you want left out of a `.noise`.

`ac=15k` gives a resistor another value for small signals, as in ngspice: `.ac`, `.noise`, `.pz` and `.sp` have it, and everything else the first one. Its noise goes by the first. `r3 fb out 1m ac=1e18` closes a feedback loop at rest and opens it for an `.ac`. Small signals about a period, `.hbac` and the like, keep the first value, and a warning says so.

The value of an R or a C may follow voltages: `r='100+20*abs(v(a,b))'`, more on that [below](#b-and-values-that-follow-the-circuit). Where the voltage stands only in products with a zero it is gone and the value is a number, as in the resistors of GlobalFoundries' 180 nm kit, `r='r0*(1+k1*v(a,b))'` with `k1=0`. A `.step` that gives `k1` another value is refused.

A coil's current is an answer you can ask for: `i(l1)`. A resistor's is not; divide its voltage, or put a 0 V source in series.

## K, coupled coils

```spice
A transformer of one to two
v1 s 0 sin(0 1 10meg)
r1 s a 1
l1 a 0 10u
l2 b 0 40u
k1 l1 l2 0.999
rl b 0 1k
.tran 1n 500n
.meas tran high max v(b) from=300n
.end
```

```text
high                =  1.986338e+00 at=  4.254667e-07
```

A coil of `0` is a wire whose current has a name, `i(l1)`; no `K` may name it.

`k1 l1 l2 0.999` gives the two coils the mutual inductance `k * sqrt(l1 * l2)`. The dots are at their first nodes: both of `v(a)` and `v(b)` rise together, and a negative `k` turns one round. The voltage goes with the root of the inductances, so four times the henries are twice the volts.

- Three coils and more on one card, `k1 l1 l2 l3 0.9`, couple every pair of them.
- The card stands beside its coils, in the same subcircuit. It takes parameters: `k1 l1 l2 {kc}`.
- `k = 1` works and has no leakage. More than 1 is refused, and so are three coils that no real ones could be, 0.9 and 0.9 and -0.9: such a group gives more energy than it takes.
- `i(l1)` is the coil's own current.

## U, a wire of resistance and capacitance

```spice
A step at the end of a long wire
v1 in 0 pulse(0 1 0 1p 1p 1 2)
u1 in out 0 wire l=1m
.model wire urc(rperl=1meg cperl=200p)
.tran 1p 1n
.meas tran half when v(out)=0.5
.end
```

```text
half                =   7.60691e-11
```

`u1 a b ref model l=length` is a wire of `rperl` ohms and `cperl` farads a metre between `a` and `b`, its capacitance to `ref`; here 1 kohm and 200 fF over a millimetre. A long one is slower at its end than one resistor and one capacitor say: half the step is there after 0.38 `R C`, not 0.69.

It becomes a ladder of ordinary resistors and capacitors, finer at both ends, as in ngspice. How many steps it takes from `fmax`, the highest frequency you care about (1 GHz unless you say), or from `n=` on the card. `isperl` in the model puts diodes in place of the capacitors, for a diffused resistor.

## T, a cable without loss

```spice
An edge on a cable that is open at its end
v1 s 0 pulse(0 1 0 10p 10p 1 2)
r1 s a 10
t1 a 0 b 0 z0=50 td=1n
r2 b 0 1g
.tran 20p 8n
.meas tran first find v(b) at=2n
.meas tran second find v(b) at=4n
.end
```

```text
first               =  1.666667e+00
second              =  5.555556e-01
```

`t1 a+ a- b+ b- z0=50 td=1n` is a cable of 50 ohms that takes 1 ns from end to end. An edge that finds other than 50 ohms at an end comes back in part, as here: 5/6 V set out, double at the open end, and come back turned round.

- The length is `td=`, or `f=` and `nl=`, a frequency and how many of its waves fit; a quarter without `nl=`.
- Each end has a reference of its own, its second node. The two ends touch through the line alone.
- `v(t1#i1)` and `v(t1#i2)` are the currents into either end, in ampere: ngspice's names, for a `.save` and a `.meas` too.
- `ic=v1,i1,v2,i2` is what the ends stand at when a `.tran` starts with `uic`.
- `rel=` and `abs=`, by which ngspice decides which edges it follows, are read and steer nothing, and the program says so once. A step here goes as far as the wave stays straight, which a line knows a delay ahead; `reltol` steers how straight.
- Behind a fast driver give `.tran` a longest step well under the edge: a SkyWater inverter on an open 0.7 ns line is up to 84 mV off with steps of 20 ps, 18 mV with 5 ps and 4 mV with 2 ps, of 1.8 V; ngspice 102, 22 and 4 mV, with four to five times the points.
- No step is longer than half the shortest delay, so a very short line in a long run costs many points: 1 ps of line over 5 ns are 10,000. Where so short a line does not matter, a plain wire is the better model; over ten million steps the program says so before it starts.
- It works in `.op`, `.dc`, `.ac`, `.noise`, `.sp`, `.tf`, `.sens` at rest and `.tran`, not in `.pz`, `.trannoise`, `.pss`, `.hb` and what rests on those two.

## O and Y, a cable that loses

```spice
Thirty centimetres of a board's trace, matched at both ends
v1 s 0 pulse(0 1 0 20p 20p 1 2)
r1 s a 50
o1 a 0 b 0 trace
r2 b 0 50
.model trace ltra r=20 l=300n c=120p len=0.3
.tran 20p 60n
.meas tran front find v(b) at=2n
.meas tran late find v(b) at=60n
.end
```

```text
front               =  4.709691e-01
late                =  4.716991e-01
```

`o1 a+ a- b+ b- model` is a line of `r` ohms, `l` henries and `c` farads a metre, `len` metres long: here 50 ohms, 1.8 ns and 6 ohms along it. The front comes out smaller by `exp(-3/50)`, and the rest creeps after it until the 6 ohms are plain resistance: 50 of 106. ngspice calls the model `ltra`; `y1 ... model` with `.model name txl`, whose length is `length=`, or `len=` on the card, is the same line here.

- Without `r` it is a `T`, to the last bit, and all that is said of a `T` holds: a reference at each end, half a delay a step, the analyses. The currents into the ends are `v(o1#i1)` and `v(o1#i2)`, and for a `Y` `y1#branch1` and `y1#branch2`. An `O` starts from `ic=v1,i1,v2,i2` under `uic`, a `Y` from rest. Give a state the line can rest in: `i2=-i1`, and `r len` times `i1` between `v1` and `v2`; else a warning says that its first steps are nobody's to tell.
- `g`, a leak along the line, is refused, as in ngspice. A line of `r` and `c` alone has no delay: that is a [`U`](#u-a-wire-of-resistance-and-capacitance).
- The words by which ngspice's `ltra` steps and forgets (`rel`, `abs`, `compactrel`, `truncnr`, `quadinterp`, ...) steer nothing here.
- Against ngspice: its `ltra` comes to these numbers as its steps go to nothing. Its `txl` does not: on a line whose `r len` is 1.4 times `sqrt(l/c)` the far end settles 4% above the source, and here where Ohm's law has it.
- Its loss makes no noise, as in ngspice: in a `.noise` that asks for it, put part of `r` outside as resistors.
- Not built: `P`, several lines coupled.

## V and I

```text
v1 plus minus 1.8
i1 from to 1m
```

A voltage source holds `plus` above `minus`. **A current source pushes its current out of its second node**: `i1 0 out 1m` sends 1 mA into `out`. Everything about their shapes is in [chapter 4](4-sources.md).

A voltage source of 0 V is an ammeter. `i(vsense)` is the current that enters its first node and leaves its second.

## E, G, F, H

```spice
Every linear controlled source
v1 in 0 1
r1 in x 1k
vs x  0 0
e1 e 0 in 0 2
g1 0 g in 0 1m
f1 0 f vs 3
h1 h 0 vs 500
re e 0 1k
rg g 0 1k
rf f 0 1k
rh h 0 1k
.op
.end
```

```text
Operating Point: 1 point
  v(in)                    1.000000e0
  v(x)                     0.000000e0
  v(e)                     2.000000e0
  v(g)                     1.000000e0
  v(f)                     3.000000e0
  v(h)                     5.000000e-1
  i(v1)                    -1.000000e-3
  i(vs)                    1.000000e-3
  i(e1)                    -2.000000e-3
  i(h1)                    -5.000000e-4
```

`e1` is twice `v(in)`. `g1` drives 1 mA for each volt of `v(in)`, out of its second node like any current source. `f1` and `h1` follow the current of a voltage source, here the ammeter `vs`, which stands in the same body or, named by its path, inside a call of it: `f2 b 0 v.x1.vs 2`. `m=` counts them side by side. The factor may be named, `gain=2`, and the element may say what it is before what it follows: `e1 e 0 vcvs in 0 2`, and so `vccs`, `cccs` and `ccvs`.

Makers write their op-amps with `poly` and `table`, and both are read:

```spice
Sources of a macromodel
va a 0 2
vb b 0 3
vs s 0 0
i1 0 s 10m
e1 y 0 poly(2) (a,0) (b,0) 1 2 3 0 0.5
f1 0 f poly(1) vs 0 1 5
e2 z 0 table {v(a,b)} = (-5,-1) (0,0) (5,1)
b1 w 0 v=100*i(vs)
ry y 0 1k
rf f 0 1k
rz z 0 1k
rw w 0 1k
.op
.end
```

```text
Operating Point: 1 point
  v(a)                     2.000000e0
  v(b)                     3.000000e0
  v(s)                     0.000000e0
  v(y)                     1.700000e1
  v(f)                     1.050000e1
  v(z)                     -2.000000e-1
  v(w)                     1.000000e0
  i(va)                    0.000000e0
  i(vb)                    0.000000e0
  i(vs)                    1.000000e-2
  i(e1)                    -1.700000e-2
  i(e2)                    2.000000e-4
  i(b1)                    -1.000000e-3
```

`poly(2)` says that two voltages follow, then come the coefficients: of 1, of `a`, of `b`, of `a^2`, `ab`, `b^2`, then of the cubes. So `e1` is `1 + 2a + 3b + ab/2`. An `F` or an `H` names voltage sources instead of nodes, up to 64 controls either way. **One coefficient alone is a constant here, as in ngspice up to 44, and the slope in SPICE 2 and HSPICE**; later ngspices refuse it, and a warning says so.

A `table` goes from left to right through its pairs, in straight lines, and stays level past the ends. As in ngspice each corner is rounded, over a tenth of the shorter line beside it, so at the corner itself it misses the pair by a quarter of that width times the change of the slope. `e2 z 0 a b table=(-5,-1, 0,0, 5,1)` is another way to write `e2`; there a corner takes a thousandth.

An op-amp that rings needs finer steps than SPICE's rule gives. ngspice sets `trtol=1` by itself for a deck with `poly` or `table`; here every deck's steps are held about that close ([how the time step is chosen](7-analyses.md#how-the-time-step-is-chosen)). For a ring with little damping say `reltol=1e-6` besides, at which an OPA1611 was within a millivolt in both programs.

An ideal amplifier is an E with a large gain. Give it a real one, 1e5 and not 1e12, and the solver will thank you.

## B, and values that follow the circuit

```spice
What follows the circuit
v1 in 0 2
b1 sq 0 v=v(in)^2
rs sq 0 1k
g1 0 g value={1m*v(in)*v(sq)}
rg g 0 '500*(1+0.1*v(g))'
.op
.end
```

```text
Operating Point: 1 point
  v(in)                    2.000000e0
  v(sq)                    4.000000e0
  v(g)                     6.666667e0
  i(v1)                    0.000000e0
  i(b1)                    -4.000000e-3
```

A `B` gives volts (`v=`) or amperes (`i=`, from its first node through itself to its second) by a formula of the circuit's voltages, `v(a)` or `v(a,b)`, and of currents, `i(v1)`. `E` with `value={...}` or `vol='...'` and `G` with `value={...}` or `cur='...'` do the same. After the formula may stand `m`, `tc1`, `tc2`, `temp`, `dtemp` and `reciproctc`. All of ngspice's functions but `pwl`, `table` and the ones that round (`nint`, `int`) are known. A formula may be of any length. It may not follow the time. What stands inside a call has the call's name before it: `v(x1.mid)` is a node in `x1`, `i(v.x1.vs)` a current there. `i(x)` is the current through a `V`, `E`, `H`, `L` or `B`, from its first node to its second; for any other element put a `V` of 0 volts in series. Each element whose current a formula or a `poly` follows costs the solver four unknowns, however many follow it; a voltage costs none. So does each part of a formula that is too long for one source, 64 operations, 32 numbers or 8 nodes: two unknowns.

A build that names its models itself needs `bsource`, `bsource_i` and `bsource_q` among them; a plain one has all three.

**A capacitor by formula keeps its charge here, and loses some in ngspice.** Written as a charge, `c1 a 0 q='1p*(v(a)+0.1*v(a)^2)'`, both agree. Written as farads, `c='1p*(1+0.2*v(a))'`, ngspice 47 takes the farads at each moment times the change of the voltage. That sum does not come back to zero: a gf180 MOS capacitor lost 12% of a swing in ten pulses at ngspice's own time steps. Here the farads are integrated and the charge is exact, so expect the two to differ. That works for whole powers of the capacitor's own voltage and for `tanh` of a line in it; any other shape is refused, and you write the charge yourself.

What differs from ngspice 47, and is said when a deck uses it:

- `tc1` and `tc2` multiply a capacitor by formula, as ngspice's manual has it and as they do a plain one. ngspice 47 divides by them.
- The coefficients of a formula count from `tnom`, as the manual has it. ngspice 47 counts from 27 degrees.

A power of a negative number has the slope of its value in `.ac`; ngspice's has the wrong sign for `v(a)^3`. As in ngspice, `temp`, `dtemp` and the temperature coefficients of a `.model` are left out for an R or a C by formula, with a word, and such a resistor makes no noise.

## S, W

A switch is a resistance with two values. It closes where its control rises through `vt + vh` and opens where it falls through `vt - vh`; in between it stays as it is. Here one empties the capacitor that closes it:

```spice
A capacitor that empties itself
v1 in 0 5
r1 in c 1k
c1 c 0 1n
s1 c 0 c 0 trigger
.model trigger sw(vt=2.5 vh=1 ron=10)
.tran 10n 5u uic
.meas tran top max v(c)
.meas tran bottom min v(c) from=2u
.meas tran period trig v(c) val=2.5 rise=2 targ v(c) val=2.5 rise=3
.end
```

```text
top                 =  3.500000e+00 at=  4.627437e-06
bottom              =  1.499917e+00 at=  2.068395e-06
period              =  8.558716e-07 targ=  2.404898e-06 trig=  1.549026e-06
```

By hand the period is 855.878 ns. A time step ends where a control passes its level, so the turn is not late by a step.

No step ends where a formula jumps: a comparator written `b1 q 0 v=v(a)>v(b) ? 5 : 0` turns late or early by part of a step, which was at most 0.6% of a period at 200 steps a turn in 40 such oscillators, and 4% in ngspice 47. A switch beside it that senses the same difference and carries nothing has the steps end there, `s9 a 0 a b watch` with `.model watch sw(vt=0 vh=0 ron=1e12 roff=1e13)`: 40 such oscillators were then right to 5e-6, for 1.8 to 2.7 times the points.

This circuit has no operating point: closed or open, its switch wants to be the other. Without the `uic` it begins as with it, and a warning says so ([refusals](9-refusals.md)).

A `W` follows the current of a voltage source as `F` does, and its `.model name csw(it= ih= ron= roff=)` takes amperes. `ron` is 1 ohm unless given, `roff` 1e12. An operating point that finds the control between the two levels has the switch open; `on` closes an `S` there, and does nothing for a `W`, as in ngspice 47. With `vh` negative a switch turns when its control enters the band, from either side, as ngspice's does.

Where the circuit has no point with the switch open, it is closed there: a clamp that is only held closed by its own band, say. What starts from such a point starts with the switch as the point has it, a run and `.ac`, `.tf`, `.noise` and the rest alike.
ngspice 47 has every closed switch open in its small signals: 300 ohm into a closed switch of 50 is 0.142857 in its `.op` and 0.9999997 in its `.ac`, where by hand and here it is 0.142857 in both.

PSpice's `vswitch` goes smoothly from `roff` to `ron` and remembers nothing. It is not read; SPRack writes it as an `R` by formula ([language](2-language.md)).

Give a switch that moves its own control some `vh`: without it there is no answer to find. `.dc` over a switch with `vh` is refused, for the points of a sweep do not know where the one before left it; so is `.pss`, and a switch without `vh` has its period there, and its small signals by `.pac` and noise by `.pnoise`.

## D, Q, M, J, Z

All need a `.model` ([chapter 5](5-models.md)).

`N1 d g s b model w=1u l=0.13u` is the form in which ngspice takes a device it has loaded, and IHP's kit writes its transistors so. It is whatever its `.model` says, `psp103va` for one, and needs nothing loaded here; a kind that is in no build is named. The last node of BSIM-CMG (`level=72`), `hicumL2va`, `hicumL0va`, `psp103tva`, `psp104tva` and `l_utsoi` is the transistor's temperature. `N1 d g s b model` may leave it out: the transistor still heats itself if its card says so. Name it on such a card, `N1 d g s b t model`, to read how many kelvin it is above the circuit. A card that does not heat itself leaves that node alone, but for the last three, which hold it near 0. Something else has to hold it then, `rt t 0 1g`, or the node is refused; ngspice's own examples have such a resistor.

```text
d1 a k dfast [2]                         the area, relative to the model's
q1 c b e npn1 [2]                        the same
m1 d g s b nch w=1u l=0.1u [m=2] [nf=1] [ad= as= pd= ps= nrd= nrs= sa= sb= sd=]
```

Sizes are in metres. Any other key is handed to the model as it is, and one it does not have is refused. `m=2` is two devices side by side.

## N, a module of your own

`n1 a b c name [parameter=value ...]` is also an element of a module of Verilog-A that the deck brings with `.hdl` ([your own Verilog-A](5-models.md#your-own-verilog-a)): as many nodes as the module has ports, in their order, and those at the end may be left out. `name` is the module's, or that of a `.model` of it.

Next: [sources](4-sources.md).
