# Reference

## A deck

```text
Title                              always the first line
* comment
elements and cards, in any order
.end                               may be left out
```

`+` continues a line. `*` and `#` open a comment line, `;` and `//` end a line, `$` after a blank does too. Case does not matter.

## Elements

| Card | |
|---|---|
| `Rname a b value\|model [w= l= tc1= tc2= m= scale= temp= dtemp= noisy= ac=ohms]` | also `r=value`; `ac=`: to small signals |
| `Cname a b value\|model [w= l= tc1= tc2= m= scale= temp= dtemp= ic=volts]` | `ic=` counts under `uic` |
| `Lname a b value\|model [tc1= tc2= m= scale= temp= dtemp= ic=amperes]` | `ic=` counts under `uic` |
| `Tname a+ a- b+ b- z0=ohms td=seconds` | or `f=hertz [nl=waves]` for `td`; `[ic=v1,i1,v2,i2]` |
| `Oname a+ a- b+ b- model [ic=v1,i1,v2,i2]` | `.model name ltra([r=] l= c= len=)`, a metre and metres |
| `Yname a+ a- b+ b- model [len=metres]` | `.model name txl([r=] l= c= length=)` |
| `Uname a b ref model l=length [n=steps]` | `.model name urc(rperl=1000 cperl=1p k=1.5 fmax=1g [isperl= rsperl=])` |
| `Kname Lname Lname [Lname ...] k` | every pair of them coupled, `M = k sqrt(L1 L2)` |
| `Vname + - [dc] value [ac mag [phase]] [shape]` | |
| `Iname from to [dc] value [ac mag [phase]] [shape] [m=]` | the current leaves the second node |
| `Ename + - c+ c- gain` | |
| `Ename + - poly(n) c1+ c1- ... p0 p1 ...`, `Fname + - poly(n) vname1 ... p0 p1 ...` | so `G` and `H` |
| `Ename + - table {formula} = (x,y) (x,y) ...` | so `G`; or `Ename + - c+ c- table=(x,y, ...)` |
| `Gname from to c+ c- siemens [m=]` | |
| `Fname from to Vname gain [m=]` | |
| `Hname + - Vname ohms` | |
| `Sname a b c+ c- model [on]` | `.model name sw(vt= vh= ron= roff=)` |
| `Wname a b Vname model [on]` | `.model name csw(it= ih= ron= roff=)` |
| `Dname anode cathode model [area] [m=]` | an area without its name stands right behind the model, here and below; elsewhere `area=` |
| `Qname c b e [s] model [area] [m=]` | |
| `Mname d g s b model [w= l= m= nf= ad= as= pd= ps= nrd= nrs= sa= sb= sd= ...]` | `vdmos`: no `b` |
| `Jname d g s model [area] [m=]`, `Zname d g s model [area] [m=]` | |
| `Nname nodes... module\|model [parameter=value ...] [m=] [temp=\|dtemp=]` | of a module that an `.hdl` brings, or a built-in by its module's name |
| `Xname nodes... subcircuit [key=value ...] [m=]` | |

## Shapes

```text
pulse(low high [delay rise fall width period])
sin(offset amplitude [frequency delay damping phase])
pwl(t1 v1 t2 v2 ...) [td=delay]
```

## Structure

| Card | |
|---|---|
| `.param name=value ...`, `.param f(a,b)='expression'` | |
| `.func f(a,b) {expression}` | |
| `.subckt name nodes... [key=default ...]` ... `.ends` | also `.macro` ... `.eom` |
| `.model name type [(] key=value ... [)]` | `name.1`, `name.2` are bins |
| `.global node ...` | |
| `.include "file"` | |
| `.hdl "module.va"` | [a module of Verilog-A](5-models.md#your-own-verilog-a); `.include` of a `.va`, `.vams` or `.veriloga` does the same |
| `.lib "file" section`; in the file `.lib section` ... `.endl` | |
| `.if (condition)` `.elseif (condition)` `.else` `.endif` | in a subcircuit each call's to answer |

## Analyses

| Card | |
|---|---|
| `.op [time ...]` | with times, the state of the `.tran` at them |
| `.dc name start stop step [name start stop step]` | a source, R, C, L, a parameter or `temp` |
| `.ac dec\|oct\|lin points from to` | |
| `.tran step stop [start [longest]] [uic]` | `.matex step stop` is read as one, and told |
| `.noise v(out) source [dec\|oct\|lin points from to] [1]` | with the number behind it also the part of every element; without a sweep the `.ac`'s |
| `.tf v(out)\|i(source) source` | |
| `.sens v(out)\|v(a,b)\|i(source)` | an output between two nodes in `.tf`, `.noise`, `.pz`, `.pnoise`, `.hbnoise` and `.trannoise` too |
| `.pz` | the circuit's poles |
| `.pz in+ in- out 0 vol\|cur pol\|zer\|pz`, `.pz v(out) source` | of a transfer from a voltage source, or from a current into `in+` and out of `in-` |
| `nearest=<n>` at the end of any of them | the `n` poles and `n` zeros nearest to zero, all without it |
| `.sp dec\|oct\|lin points from to` | sources with `portnum`, 1 and up |
| `.four frequency v(a) v(a,b) i(v1) [harmonics]` | the last period of the `.tran` above it |
| `.fft v(a) [np=1024] [start=] [stop=] [window=rect] [alfa=3] [format=norm\|unorm] [freq=]` | |
| `.pss [v(node)] frequency [points]` | `v(node)`: an oscillator, the frequency a guess |
| `.hb [v(node)] frequency [harmonics]`, `.hb tones=f nharms=k` | |
| `.hb tones=f1 f2 .. nharms=k1 k2 .. [intmodmax=m] [subharms=s] [ss_tone=i]` | a row a product, by its frequency; `intmodmax` says which are printed |
| `.qpss f1 f2 [k1 [k2]]` | the height of every product of both signs |
| `.hbac dec\|oct\|lin points from to [frequency [harmonics [sidebands]]]` | of the `.hb` above, or its own tone |
| `.hbnoise v(out) source dec\|oct\|lin points from to [frequency [harmonics]]` | the same |
| `.pac frequency dec\|oct\|lin points from to [sidebands]` | |
| `.hbxf v(out) dec\|oct\|lin points from to [frequency [harmonics]]` | the same |
| `.pxf [v(out)] frequency dec\|oct\|lin points from to` | without an output the last node of the deck |
| `.pnoise v(out) source dec\|oct\|lin points from to frequency` | |
| `.ptdnoise v(out) time=<moment> dec\|oct\|lin points from to` | at the tone of the `.pss` or `.hb` above; `time=lin 3 250n 750n` for several moments |
| `.trannoise v(out) [points=20] [time=]` | of the `.tran` above |
| `.ic v(node)=value ...` | where a transient starts, held while its operating point is solved; with `uic` without one |
| `.nodeset v(node)=value ...` | |
| `.temp degrees [degrees ...]`, `.option key=value ...` | [the options](7-analyses.md#options) |

## Runs and results

| Card | |
|---|---|
| `.mc runs [sigma] [seed=1] [first=0] [levels=3]` | [Monte Carlo](8-test-benches.md#monte-carlo); `sigma`: every element strays by that share of itself; `levels=3`: three values a number, for a sigma in less time |
| `.variation` ... `.end_variation`, with `.local_variation`, `.global_variation`, `.element_variation` inside | [how far each thing strays](8-test-benches.md#how-far-each-thing-strays-in-one-place): `nmos nch vto='avt*1u/sqrt(w*l)'`, `r r=10%` |
| `.dcmatch v(out[,ref])`, `.dcsens v(out)`, `.acmatch v(out)` | [who makes the spread](8-test-benches.md#who-makes-the-spread): sigma and its causes, the causes alone, over the `.ac` |
| `.step [lin\|dec\|oct] [param] name start stop step`, `.step [param] name list value ...` | `dec` and `oct`: the last number is points a decade or octave |
| `.save v(a) v(a,b) i(v1) node v1#branch` | |
| `.probe v(a) i(v1)` | beside a `.save` its names are kept too |
| `.save [all] @m1[gm] @m.x1.m1[id]` | values inside a device, in `.op`, `.dc` and `.tran` |
| `.dc\|.ac\|.tran ... sweep optimize=name results=a[,b ...] [model=how]` | [a search](8-test-benches.md#letting-the-simulator-find-the-sizes), one card a deck; `a`, `b`: `.meas` cards with a goal, of any analysis |
| `.param x=name(guess, least, most [, step [, grid]])` | what it moves; the name begins with `opt`, and `optrange` belongs to all |
| `.model how opt [itropt=400] [relin=1e-4] [relout=1e-4] [method=bisection\|passfail]` | `level=2`, `level=3` are the two methods |
| `.meas ... goal=x\|<x\|>x [weight=1] [minval=1e-12]` | what a search wants of it |
| `.meas tran\|ac\|dc\|noise\|dcmatch\|acmatch name trig ... targ ...` | `trig v(a) val=x rise\|fall\|cross=n\|last [td=]`, or `at=x` |
| `.meas ... name find q at=x`, `find q when q=x` | |
| `.meas ... name when q=x\|q [rise= fall= cross= td=]` | |
| `.meas ... name avg\|rms\|min\|max\|min_at\|max_at\|pp\|integ q [from= to=]` | |
| `.meas ... name deriv q at=x` | |
| `.meas ... name param='expression'` | of earlier results and parameters, with every function and operator of a `.param` |
| any `x`, `[from= to= td=]` | a number, an expression, or one of earlier results but those of a `param=` |

`q` is `v(a)`, `v(a,b)`, `i(source)`, `par('expression')` of these, and of `time` in a `.tran`, for `ac` also `vm vdb vp vr vi`, and for `noise` `inoise_spectrum`, `onoise_spectrum` or another column's name. `find inoise_total` and `find onoise_total` need no `at=`; with one it is the total up to there.

Read and ignored: `.end .title .print .plot .graph .width .protect .unprotect .csparam`, and options about printing.

## Names of results

| Name | |
|---|---|
| `v(node)`, `v(x1.node)` | a voltage, inside a call with its path |
| `i(v1)`, `i(l1)`, `i(e1)`, `i(h1)`, `i(x1.v1)` | the current that enters the first node; a card may say `i(v.x1.v1)` too |
| `time`, `frequency` | the axis of `.tran`, and of `.ac` and `.noise` |
| `v(v-sweep)`, `i(i-sweep)`, `temp-sweep`, `res-sweep`, the parameter's name | the axis of a `.dc` |
| `onoise_spectrum`, `inoise_spectrum`; `onoise_total`, `inoise_total` | `.noise` |
| `onoise_r1`, `onoise_r1_thermal` | the part of an element and of one of its sources, where a card names it or the `.noise` ends in a number |
| `onoise_total_r1`, `inoise_total_r1_thermal` | the same over the whole band, at the output and at the input |
| `transfer_function`, `output_impedance_at_v(out)`, `v1#input_impedance` | `.tf` |
| `r1`, `v1`, `x1.r3`, `e1_gain` | `.sens` |
| `pole(1)`, `zero(1)` | `.pz` |
| `s_2_1`, `y_2_1`, `z_2_1`; `v(v1#res)` | `.sp`: into port 2 from port 1; the source behind a port's impedance |
| `harmonic`, `frequency`, `magnitude`, `phase_deg`, `normalized_magnitude`, `normalized_phase_deg` | `.four` |
| `v(out)_h0`, `v(out)_h1`, `v(out)_h-1` | `.pac`, `.hbac`: at the signal's frequency, one tone above, one below |
| `v(out)_h[1,-1]`, `pxf_h[1,-1](a)` | the same about several tones: a number a tone |
| `pxf_h0(a)`, `pxf_h-1(v1#branch)` | `.pxf`, `.hbxf`: the output's volts for an ampere into node `a`, for a volt in `v1` one tone below |
| `frequency`, `period` of `Oscillation Frequency` | an oscillator's `.pss` or `.hb` |
| `onoise` | `.trannoise`, in volts |
| `ptdnoise_density` | `.ptdnoise`, in V²/Hz |
| `fundamental`, `thd_percent`, `snr_db`, `sndr_db`, `enob_bits`, `sfdr_db` | `.fft` |
