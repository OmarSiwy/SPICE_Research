# 1. Your first netlists

## A divider

```spice
Voltage divider
v1 in 0 3
r1 in out 1k
r2 out 0 2k
.op
.end
```

- **The first line is the title.** Always. If you start with an element, it is lost.
- **Each line is one element.** Its first letter says what it is: `v` a voltage source, `r` a resistor. The rest of the name is yours: `v1`, `rload`, `r_feedback`.
- **After the name come the nodes** the element connects. A node is any word: `in`, `out`, `7`. Elements that name the same node are wired together. Node `0` is ground, and every circuit needs it.
- **Then the value.** `1k` is 1,000 ohms, `3` is 3 volts.
- **Lines that start with a point are cards**: they ask for something. `.op` asks for the operating point, the voltages and currents at rest. `.end` closes the deck; you may leave it out.

It prints:

```text
Operating Point: 1 point
  v(in)                    3.000000e0
  v(out)                   2.000000e0
  i(v1)                    -1.000000e-3
```

`i(v1)` is negative. The current through a source is counted from its first node, through the source, to its second. A supply that delivers current therefore shows a minus sign, in every SPICE.

## An RC step

A transient follows the circuit in time. The source is a pulse: 0 V, then 1 V, after a delay of 1 us, with edges of 1 ns, 10 us wide, every 20 us.

```spice
RC low-pass: its step
v1 in 0 pulse(0 1 1u 1n 1n 10u 20u)
r1 in out 1k
c1 out 0 1n
.tran 10n 8u
.meas tran rise trig v(out) val=0.1 rise=1 targ v(out) val=0.9 rise=1
.meas tran final max v(out)
.end
```

`.tran 10n 8u` runs 8 us. The first number is the step you want printed; the simulator chooses its own steps to stay accurate, never longer than this one.

`.meas` turns a curve into a number. The first one starts a stopwatch when `v(out)` first rises through 0.1 V and stops it when it first rises through 0.9 V.

```text
Transient Analysis: 819 points

  Measurements for Transient Analysis

rise                =  2.197197e-06 targ=  3.303062e-06 trig=  1.105865e-06
final               =  9.990877e-01 at=  8.000000e-06
```

Theory says the rise time of an RC is 2.197 RC, here 2.197 us.

## An RC corner

`.ac` asks for small signals: the response to a sine of every frequency, around the operating point. The source that carries it says `ac 1`.

```spice
RC low-pass: its corner
v1 in 0 dc 0 ac 1
r1 in out 1k
c1 out 0 1n
.ac dec 50 1k 100meg
.meas ac corner when vdb(out)=-3.0103 fall=1
.meas ac far find vdb(out) at=10meg
.end
```

`dec 50 1k 100meg` is 50 points a decade from 1 kHz to 100 MHz. Mind the spelling: `meg` is a million, `m` is a thousandth, in capitals too. `vdb(out)` is the output in decibels.

```text
AC Analysis: 251 points

  Measurements for AC Analysis

corner              =   1.59155e+05
far                 =  -3.596470e+01
```

The corner is at 1 / (2 pi R C) = 159.155 kHz.

## Three rules to remember

1. The first line is a title, not an element.
2. `m` is milli, `meg` is mega. `1M` is a thousandth.
3. Every node needs a path to ground that direct current can take. A node that only capacitors hold has no level of its own: it gets one, with a warning ([`.op`](7-analyses.md#op)), and a current into it has nowhere to go.

Next: [the language in full](2-language.md).
