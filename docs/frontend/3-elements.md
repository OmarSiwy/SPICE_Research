# 3. Elements

The first letter of a name chooses the element. `[x]` may be left out. `key=value` pairs come in any order after what is shown.

| Letter | Element | Card |
|---|---|---|
| `R` | resistor | `r1 a b 1k` |
| `C` | capacitor | `c1 a b 1p` |
| `L` | inductor | `l1 a b 1n` |
| `V` | voltage source | `v1 plus minus 1.8` |
| `I` | current source | `i1 from to 1m` |
| `E` | voltage by a voltage | `e1 plus minus cplus cminus gain` |
| `G` | current by a voltage | `g1 from to cplus cminus siemens` |
| `F` | current by a current | `f1 from to vname gain` |
| `H` | voltage by a current | `h1 plus minus vname ohms` |
| `D` | diode | `d1 anode cathode model` |
| `Q` | bipolar transistor | `q1 collector base emitter [substrate] model` |
| `M` | MOS transistor | `m1 drain gate source bulk model w=1u l=0.1u` |
| `J` | JFET | `j1 drain gate source model` |
| `Z` | MESFET, HFET | `z1 drain gate source model` |
| `X` | a subcircuit | `x1 nodes... name` ([chapter 6](6-blocks.md)) |

`K`, `B`, `S`, `W`, `T`, `O`, `P`, `U`, `Y`, `N` and `A` are refused by name: [chapter 9](9-refusals.md).

## R, C, L

```text
r1 a b 1k [tc1=0.001 tc2=1e-6] [m=2] [scale=1] [dtemp=0] [temp=27] [noisy=1]
r2 a b mymodel w=1u l=10u
c1 a b 1p
l1 a b 1n
```

The value at temperature T is `value * (1 + tc1 (T - 27) + tc2 (T - 27)^2)`. `m=2` is two of them side by side. With a `.model` of type `r`, a resistance comes from a sheet resistance and a size: `rsh * l / w`. A capacitor does the same with `cj` and `cjsw`.

`noisy=0` gives a resistor that makes no thermal noise: a load you want left out of a `.noise`.

A value may not follow a voltage or a current yet: `r='100+v(a,b)'` is refused. Where the voltage stands only in products with a zero it is gone and the value is a number, as in the resistors of GlobalFoundries' 180 nm kit, `r='r0*(1+k1*v(a,b))'` with `k1=0`. A `.step` that gives `k1` another value is refused.

A coil's current is an answer you can ask for: `i(l1)`. A resistor's is not; divide its voltage, or put a 0 V source in series.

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

`e1` is twice `v(in)`. `g1` drives 1 mA for each volt of `v(in)`, out of its second node like any current source. `f1` and `h1` follow the current of a voltage source, here the ammeter `vs`, which must stand in the same body. `m=` counts them side by side.

An ideal amplifier is an E with a large gain. Give it a real one, 1e5 and not 1e12, and the solver will thank you.

## D, Q, M, J, Z

All need a `.model` ([chapter 5](5-models.md)).

```text
d1 a k dfast [2]                         the area, relative to the model's
q1 c b e npn1 [2]                        the same
m1 d g s b nch w=1u l=0.1u [m=2] [nf=1] [ad= as= pd= ps= nrd= nrs= sa= sb= sd=]
```

Sizes are in metres. Any other key is handed to the model as it is, and one it does not have is refused. `m=2` is two devices side by side.

Next: [sources](4-sources.md).
