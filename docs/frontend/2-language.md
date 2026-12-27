# 2. The language

## Lines

One element or card a line. A line that starts with `+` goes on where the line before it stopped, however many comments stand between:

```text
m1 out in 0 0 nch   $ a transistor
+ w=1u l=0.1u
* this comment does not end the card
+ ad=0.2p as=0.2p
```

A line that ends in `\\` goes on in the next, which then begins without a `+`.

Case does not matter: `R1`, `r1`, `.TRAN` and `.tran` are the same. Blanks and tabs are the same, and as many as you like. Parentheses around nodes and commas between them are allowed: `r1 (in, out) 1k`.

## Comments

| Written | Where |
|---|---|
| `* text`, `# text` | a whole line |
| `; text`, `// text` | the rest of any line |
| `$ text` | the rest of a line, after a blank or a comma |

Inside quotes these are ordinary characters.

## Numbers

`1.5`, `-3`, `2e-9` and `2d-9` are numbers. A letter right after one scales it:

| Suffix | Factor | | Suffix | Factor |
|---|---|---|---|---|
| `t` | 1e12 | | `u` | 1e-6 |
| `g` | 1e9 | | `n` | 1e-9 |
| `meg` | 1e6 | | `p` | 1e-12 |
| `k` | 1e3 | | `f` | 1e-15 |
| `m` | 1e-3 | | `a` | 1e-18 |
| `mil` | 25.4e-6 | | | |

Letters after the suffix are ignored, so units may be written: `10pF`, `5kOhm`. **`F` alone is femto**: `1F` is 1e-15, not a farad. Everything is in SI units: ohms, farads, henries, metres, seconds.

## Names

An element's name starts with its letter, and stands once in a body: a second `r1` is refused, with the place of the first. A node's name is any word without blanks, `=`, `(`, `)` or `,`: `out`, `n12`, `data[3]`, `vdd!`. `0`, `gnd` and `ground` are ground; `ground` is not in ngspice, and a deck that has it is told so once. Do not start a node with a digit unless it is a number, or a human will misread it; the simulator does not mind.

## Parameters

`.param` gives a value a name. Use it in braces:

```spice
A divider by parameters
.param vin=5 ratio=0.25 rtot=10k
.param rbot={ratio*rtot} rtop={rtot-rbot}
v1 in 0 {vin}
r1 in out {rtop}
r2 out 0 {rbot}
.op
.end
```

```text
Operating Point: 1 point
  v(in)                    5.000000e0
  v(out)                   1.250000e0
  i(v1)                    -5.000000e-4
```

- The order of `.param` cards does not matter. If a name is defined twice, the last one holds.
- `'single quotes'` mean the same as `{braces}`.
- A bare name is read as a parameter where a value stands: `r1 in out rtop`. Braces are clearer.
- After `key=` an expression may stand without braces: `w=2*wmin`.

## Expressions

| Tightest first | |
|---|---|
| `^` or `**` | power |
| `*` `/` `%` `\` | times, divide, remainder, whole division |
| `+` `-` | |
| `==` `!=` `<>` `<` `<=` `>` `>=` | give 1 or 0 |
| `&&` | |
| `\|\|` | |
| `a ? b : c` | `b` when `a` is not 0, else `c` |

`!x` is 1 when `x` is 0. Two rules surprise: `x^y` is the power of the **absolute** value, so `(-2)^3` is 8 (write `pow(-2,3)` for -8; in the formula of a source, which is another part of ngspice, `(-2)^3`, `pow(-2,3)` and `pwr(-2,3)` are all -8), which is ngspice's rule; and a minus is of the power behind it, so `-2^2` is -4 and `2*-3^2` is -18. ngspice has that in the formula of a source, but in a `.param` and in braces a minus behind an operator is the number's, 18, or lands in the exponent before a name: `2*-a^2` is `2*a^-2`. The program names the first such line of a deck; `2*(-3^2)` and `2*(-3)^2` mean the same in both.

Functions of one value: `sqrt sqr abs exp ln log log10 sin cos tan asin acos atan arctan sinh cosh tanh asinh acosh atanh int nint floor ceil sgn`. `log` is the natural logarithm, like `ln`. Of two: `pow(x,y)`, `pwr(x,y)` (power of the absolute value), `min(a,b)`, `max(a,b)`. Of three: `ternary_fcn(a,b,c)`, the same as `a ? b : c`. Angles are in radians.

A value that comes to no number, `{1/0}` or `{sqrt(-4)}`, is refused where it stands.

`agauss gauss unif aunif limit`, which process kits use for statistics, give their nominal value: their first argument.

`temper` is the circuit's temperature in degrees Celsius.

One `&` or `|` stands for two, as in ngspice.

Makers write their models for PSpice, whose words are not read here: `if(condition, a, b)`, `limit` of three values, `pwrs`, `stp`, `temp` and `vt` in a formula, `t_abs`, `ako:` and the smooth switch `vswitch`. SPRack writes such a file in this language: `sprack translate --from pspice --to espice maker.lib -o maker.cir`. Its numbers are those that this program gave when it read nine makers' files itself.

## Functions of your own

```spice
A function for resistors side by side
.func par(a,b) {a*b/(a+b)}
.param r1=1k r2=3k
v1 in 0 1
rs in out {par(r1,r2)}
rl out 0 750
.op
.end
```

```text
Operating Point: 1 point
  v(in)                    1.000000e0
  v(out)                   5.000000e-1
  i(v1)                    -6.666667e-4
```

`.param par(a,b)='a*b/(a+b)'` is the same.

Next: [the elements](3-elements.md).
