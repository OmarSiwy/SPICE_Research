# 7. Analyses

A deck may ask for as many as it likes. They run in the order of the cards, each on its own.

| Card | Asks |
|---|---|
| `.op` | the operating point |
| `.dc v1 0 1.8 10m` | the operating point at every value of a sweep |
| `.ac dec 20 1 1g` | the response to small signals |
| `.tran 10p 10n` | the waveforms over time |
| `.noise v(out) vin dec 20 1 1g` | the noise at an output |
| `.tf v(out) vin` | gain, input and output impedance at rest |
| `.sens v(out)` | how much each element's value moves an output |
| `.pz`, `.pz v(out) source`, `.pz in 0 out 0 vol pz` | poles; poles and zeros |
| `.step param r list 1k 2k` | everything, once per value |

## .op

The circuit at rest: capacitors open, coils wires. It is also where `.ac`, `.noise`, `.tf`, `.sens` and `.pz` start, and where a transient does, without your asking.

A node that only capacitors and gates touch has no level of its own at rest. It is given the one it would have if everything had started without charge, as in ngspice, and a warning names it: often it is a wire you forgot.

If no operating point is found, tell the solver where you expect one:

```text
.nodeset v(out)=1.2 v(fb)=0.6
```

A nodeset only starts the search there. It cannot change the answer of a circuit that has one, but it chooses between the two of a latch.

## .dc

`.dc name start stop step`. The name may be

- a voltage or a current source,
- a resistor, a capacitor or a coil,
- a parameter,
- `temp`, the temperature.

A second sweep on the same card runs around the first, which gives the curves of a transistor:

```spice
Output curves of a transistor
.model nch nmos level=1 vto=0.5 kp=200u lambda=0.1
vd d 0 1
vg g 0 1
m1 d g 0 0 nch w=10u l=1u
.dc vd 0 1.8 0.1 vg 0.6 1.8 0.3
.meas dc least min i(vd)
.end
```

```text
DC transfer characteristic: 95 points

  Measurements for DC Analysis

least               =  -1.994200e-03 at=  1.800000e+00
```

`vd` moves at every point; `vg` moves after each sweep of it.

## .ac

`.ac dec 20 1 1g`: 20 points a decade from 1 Hz to 1 GHz. `oct` counts by octaves, and `lin 100 1k 2k` spreads 100 points evenly. At least one source needs an `ac` value. The circuit is taken as linear around its operating point, so `ac 1` is a convenience, not a voltage that could be too large: `v(out)` is then the gain.

Results are complex. In `.meas`, `vm(x)` is the magnitude, `vdb(x)` the magnitude in decibels, `vp(x)` the phase in radians, `vr(x)` and `vi(x)` the two parts.

## .tran

`.tran step stop [start [longest]] [uic]`

- `step`: how fine you want to see it. The simulator never takes a longer step than this, nor longer than a fiftieth of the run.
- `stop`: the end.
- `start`: results before this time are not kept. The run still begins at 0.
- `longest`: a limit of your own on the step. Lower it when a waveform looks angular.
- `uic`: start from initial conditions instead of an operating point. Each node starts where an `.ic` card puts it, a node held by a source where the source is, and every other at 0 V.

```text
.ic v(a)=0 v(b)=1.2
.tran 1p 5n uic
```

An oscillator needs this: its operating point is a balance it would never leave.

## .noise

`.noise v(out) vin dec 20 1 1g` gives two plots. The first holds, per frequency, `onoise_spectrum`, the noise at the output, and `inoise_spectrum`, the same divided by the gain from `vin`, both in volts per root hertz, and the part of every resistor and device (`onoise_r1_thermal`). The second, `Integrated Noise`, holds the totals over the band in volts: `onoise_total` and `inoise_total`.

A total from few points a decade is rough in every simulator: it adds up what lies between the points by a rule. With 3 points a decade the `inoise_total` of a one-transistor stage was 4 % off here and 14 % in ngspice; with 1,000 the two agree to 0.05 %. Ask for 20 or more where the total matters.

## .tf, .sens, .pz

```spice
Gain, sensitivity and poles of an RLC
v1 in 0 1
r1 in a 20
l1 a out 1u
c1 out 0 1n
r2 out 0 10k
.tf v(out) v1
.sens v(out)
.pz in 0 out 0 vol pz
.end
```

```text
Transfer Function: 1 point
  transfer_function        9.980040e-1
  output_impedance_at_v(out) 1.996008e1
  v1#input_impedance       1.002000e4

Sensitivity Analysis: 1 point
  v1                       9.980040e-1
  r1                       -9.960120e-5
  r2                       1.992024e-7
  c1                       -0.000000e0
  l1                       -0.000000e0

Pole-Zero Analysis: 1 point
  pole(1)                  -1.005000e7 -3.001662e7j
  pole(2)                  -1.005000e7 3.001662e7j
```

A sensitivity is in volts per unit: `r1` says how many volts the output moves for one ohm. Poles are in radians a second. `.pz` alone gives the circuit's poles, `.pz v(out) vin` poles and zeros from a source to an output. ngspice's own form names the two nodes of the input, where a voltage source must stand, the two of the output, `vol`, and `pol`, `zer` or `pz`.

## Options

```text
.option reltol=1e-4 temp=85
```

| Option | Default | What it does |
|---|---|---|
| `reltol` | 1e-3 | the relative error allowed; 1e-4 for careful work, 1e-6 for distortion |
| `vntol`, `abstol` | 1e-6 V, 1e-12 A | the absolute errors allowed |
| `gmin` | 1e-12 S | the least conductance of a junction |
| `method=gear` | `trap` | damps the ringing that the trapezoidal rule leaves on hard edges |
| `itl1`, `itl2`, `itl4` | 100, 50, 10 | iterations for an operating point, a sweep's point, a time step |
| `trtol`, `chgtol` | 7, 1e-14 | how the time step is chosen |
| `temp` | 27 | the circuit's temperature; `.temp 85` is the same, and `.temp -40 27 85` runs the deck at each |
| `tnom` | 27 | the temperature the models were measured at |
| `scale` | 1 | multiplies transistor sizes |
| `rshunt`, `gshunt`, `cshunt` | none | a resistance, conductance or capacitance from every node to ground |
| `delmax` | none | the longest step of a transient that names none |

Options about printing are ignored. Any other is named in a warning.

Every element follows the temperature, noise excepted: that is computed at 27 degrees only, for now. An element with `temp=60` has a temperature of its own, one with `dtemp=10` is ten degrees warmer than the circuit.

Next: [test benches](8-test-benches.md).
