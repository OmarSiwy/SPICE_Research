# 4. Sources

A `V` or an `I` card can say three things, in any order:

```text
v1 plus minus [dc] 1.2   ac 1 0   pulse(0 1.2 1n 20p 20p 1n 2n)
              at rest    small    over time
                         signal
```

- **At rest**: the value for `.op` and `.dc`, and the point `.ac` works around. Leave it out and it is the value the shape has at time zero; a `dc` with nothing behind it is left out too.
- **`ac magnitude phase`**: how strongly this source drives `.ac`. The phase is in degrees. Several sources may have one; their responses add. `ac` alone is `ac 1`.
- **A shape**: what the source does in `.tran`.

If the rest value differs from where the shape starts, `.op` uses the first and `.tran` the second, as in ngspice.

## Shapes

| Shape | Arguments, in order |
|---|---|
| `pulse(` | low, high, delay, rise, fall, width, period `)` |
| `sin(` | offset, amplitude, frequency, delay, damping, phase in degrees `)` |
| `pwl(` | time, value, time, value, ... `)`, then `td=` to move it all later |

What you leave out of a pulse takes ngspice's defaults: rise and fall the print step of the `.tran`, width and period its end. An edge of 0 is an edge of one print step, never a jump. A pulse longer than its period starts anew at the period's end, from its low value, however far it had come. A sine without a frequency makes one turn in the run. The times of a `pwl` must ascend; before the first point it holds the first value, after the last the last.

```spice
Three shapes, one circuit each
vp a 0 pulse(0 1 1u 0.1u 0.1u 2u 10u)
ra a 0 1k
vs b 0 sin(0.5 0.5 1meg)
rb b 0 1k
vl c 0 pwl(0 0 1u 1 3u 1 4u 0)
rc c 0 1k
.tran 10n 5u
.meas tran on    trig v(a) val=0.5 rise=1 targ v(a) val=0.5 fall=1
.meas tran turn  trig v(b) val=0.5 rise=1 targ v(b) val=0.5 rise=2
.meas tran area  integ v(c)
.end
```

```text
Transient Analysis: 526 points

  Measurements for Transient Analysis

on                  =  2.100000e-06 targ=  3.150000e-06 trig=  1.050000e-06
turn                =  1.000000e-06 targ=  2.000000e-06 trig=  1.000000e-06
area                =   3.00000e-06 from=  0.00000e+00 to=  5.00000e-06
```

`exp(v1 v2 td1 tau1 td2 tau2)` goes from `v1` towards `v2` with the time constant `tau1` from `td1` on, and back with `tau2` from `td2` on. As in ngspice a time left out, or given as zero, is the step of `.tran`, and `td2` a step after `td1`.
`sffm`, `am`, `trnoise` and repeating `pwl` are refused.

## A clock and data

Put the numbers in parameters, and the whole bench moves when one does:

```text
.param vdd=1.2 tclk=1n edge=20p
vclk clk 0 pulse(0 {vdd} 0 {edge} {edge} {tclk/2-edge} {tclk})
vd   d   0 pwl(0 0  {2*tclk} 0  {2*tclk+edge} {vdd}  {5*tclk} {vdd}  {5*tclk+edge} 0)
```

The width of a pulse is the flat top. For a duty cycle of one half, take the edges off, as here.

Next: [models](5-models.md).
