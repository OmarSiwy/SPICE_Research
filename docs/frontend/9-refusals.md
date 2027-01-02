# 9. When a deck is refused

The reader never leaves something out in silence. What it cannot run it refuses, with the file, the line and the reason, and what it sets aside it names in a warning:

```text
amp.sp:14: refused: no .model is called this
amp.sp:22: warning: option 'convstep' is not read
```

It goes on after a fault, so one run tells you of all of them. `circuit-spice` then ends with 2.

| It says | Usually |
|---|---|
| no .model is called this | a typing mistake, or the `.lib` that defines it is missing |
| the circuit has no node but ground | the only element stands on the first line, which is the title |
| the .ic has v(vdd) at 1.2000 V, and a source ... has it at 1.8000 V | the card is older than the supply; leave the node out, or correct it |
| no coils are coupled so | a `K` above 1, or several that contradict each other |
| no .subckt is called this | the same; or the call lists a parameter without its `=` |
| this call names 4 nodes and its subcircuit 5 | a node forgotten on the `X` card |
| no parameter is called 'x' | defined in another subcircuit, or misspelled |
| no variable of the environment and no '~' is read in a path | `$PDK_ROOT/...` in an `.include` or a `.lib`: write the path out |
| option 'defw' is ngspice's, would change the answer and is not built | the message says what to write instead |
| a second value: '4k7' is 4k and a 7 to ngspice and 4.7k to others | write `4.7k` |
| this build has no model 'gummel_poon' | build with `-Dmodels=all`, or name it |
| 'x' of an R is not read; 'x' is no parameter of mos1 | a key this element does not have |
| an .if of this file has no .endif in it | they must stand in one file |
| an analysis or option card in an .if that a step turns | such cards are the whole deck's: outside the `.if`, or two decks |
| the values of this .step go by what a .step behind it moves | put that `.step` first |
| diode has no 'jtun' here, which ngspice's model has | the build's model does less than ngspice's, and its answer would be another's; a parameter ngspice does not know either is only named in a warning |
| no room: at least 1000 million points of 7 columns | the step of a `.tran` is short beside its length, or a sweep has more points than memory; the message has what is free and what needs less ([saving](8-test-benches.md#saving)) |
| what stands from here on this card is not read | more words than the card takes: HSPICE's `sweep` |
| more nodes than this element has here | a missing model name, or a blank inside an expression without braces |
| VerA refuses it: ... error[VA0908] | a module that the deck brings (`.hdl`) asks for something its compiler has no device for; the line is the module's |
| this program refuses it ... | the same, where the device would leave something out or be told wrongly |

If the first element is missing, it stood on the first line, which is the title. A card that stands there, an `.include` for one, is told; ngspice reads that one.

`NOT COMPLETE` is not a refusal: the deck was read and the analysis gave up. Mostly no operating point was found. Look for a node that only capacitors or current sources hold, two voltage sources in parallel, a voltage source that is not at 0 V straight across a coil (a warning names both; give the coil its resistance), or a feedback loop that needs a `.nodeset`. 
Some circuits have no operating point and no fault: a capacitor that a switch empties, a comparator that feeds back on itself. They never rest. A `.tran` of one runs all the same, and a warning says from where: `no operating point was found ..., and with its sources held as they stand at first this circuit never rests`. It begins as with `uic`, from the `.ic` cards, the `ic` of capacitors and coils and 0 V elsewhere, so its first turn is the way from there; leave that out of what you measure (`rise=3`), or give the moment you mean with an `.ic`. ngspice begins such a run where its own search broke off, somewhere within a turn. The program knows such a circuit by letting it go with its sources held: every node must come back to the same volts again and again. One that has a node that runs away is told as before, and so is one whose turn is longer than the run you ask for, or so large that a look at it would take a gigabyte; `uic` on its `.tran` starts those. Others have a point that the search does not find, a latch written as a formula for one (`v(c)>3.3 ? 1 : v(q)`). Let go in time they come to rest, and a `.tran` begins where that is, with a warning: `no operating point was found ..., this circuit comes to rest: it begins there`. Where such a circuit can rest in several states a `.nodeset` or an `.ic` chooses; beside an `.ic` the search has to find the point itself.

A transient that gave up on its way says at what time, `time step too small at 5.009531e-9 s`, as ngspice does, and names the voltage that still moved most, of those no source gives. The circuit has no answer there, or none the steps can find. Common reasons are a model whose current jumps, a node that no capacitance holds, and a switch whose own closing opens it: `s0 turns there without rest` names one whose every turn is undone by the next step, ten thousand times over. A wider `vh` or a small capacitor at what it senses helps, or, if it is meant to swing that fast, a shorter run. A transistor's card without overlap, fringe and junction capacitance leaves the node between two transistors in series with almost none: at 1.2 V a bare `psp103va` holds it with 6e-24 F. `.options cshunt=1e-17` gives every node 0.01 fF.
A long run has long steps, and its shortest is 1e-11 of its longest: in 50 s that is 0.01 ns. An edge or a ringing faster than that is walked over at the shortest step, and a warning says when, how often, and which source has the edge. A source's own corners are stepped on however near they are, so that a pulse of a picosecond counts whole in a run of a minute; but what the circuit does meanwhile may be faster than the steps, and what comes after may be wrong, not only less exact. What helps is a shorter run or a smaller longest step, the fourth number of `.tran`. If a ringing goes on so for ten thousand steps, the run ends.
Times that are no numbers beside each other are refused: `.tran 1n 1e-300`, or a line with `td=1e-300`, whose half is the longest step a run takes.
A model that calls `$fatal` at a voltage ends the run there: the message names the device (by its nodes where no analysis needed its name), the model and the time, and what was solved until then stays. A card at which a model calls it is refused before anything runs. `$finish` and `$stop` in a model end nothing: the run goes on without them.
`the run ends at 1.25e-3 s, for no room is left in memory`, or `on the disk`, is said of a transient that came to more points than there was room for. It ends before the system ends it, and what it has until then is kept ([a long run](8-test-benches.md#saving)).
Where the engine would not run the analysis at all, the last line says why: `refused: its matrix is singular whatever its values` is, for one, two voltage sources across one node, whose currents nothing decides.

## Not built

| Not built | Instead |
|---|---|
| `E` or `G` with `laplace`, `freq` or a gate (`and`, `or`) | an RC for a pole, `value=` for a gate ([elements](3-elements.md#b-and-values-that-follow-the-circuit)); a module of [your own](5-models.md#your-own-verilog-a) with `laplace_nd` |
| a value that follows the time, or the current of an R, C, F, G or a transistor; a source's, an inductor's or a parameter's that follows a voltage | a B, an E, a G, an R or a C by voltages and `i(v1)` ([elements](3-elements.md#b-and-values-that-follow-the-circuit)) |
| PSpice's words: `if`, `limit` of three values, `pwrs`, `stp`, `vt`, `t_abs`, `ako:`, `vswitch`, `iswitch` | `sprack translate --from pspice --to espice` writes such a file in this language ([language](2-language.md)) |
| `.dc` over a switch with `vh` | a slow ramp and `.tran` |
| `P`, coupled lines | one `O` or `T` a line, without what they couple |
| a switch under `.hb`, `.hbac`, `.hbnoise` and `.hbxf` | `.pss`, `.pac`, `.pnoise` and `.pxf` |
| a switch with `vh` under `.pss`, what rests on a period, and `.trannoise` | `vh=0`, where its control goes through the band fast; else `.tran` until it repeats, and `.four` or `.fft` |
| `sffm`, `am`, `trnoise` sources; `pwl` that repeats; `pulse` with a count | `pwl` |
| the noise of ports (`.sp ... 1`) | `.noise` with the port as its source |
| `.meas fft` | the figures `.fft` gives by itself |
| HSPICE's `sweep monte=200` | `.mc 200` |
| `ic=` on a transistor or a diode, under `uic` | `.ic` with its nodes |
| HSPICE's words behind `.dcmatch`, `.dcsens` and `.acmatch` about a listing | nothing: every cause has its column, and a warning says that they do nothing |
| `dev/gauss=` and `lot/gauss=` on a `.model` | a `.variation`: a row under `.local_variation`, or `.global_variation` |
| a negative resistance | `G` with its own nodes as control |
| a MOS of level 1, 2, 3, 6 or 9 with `tox`, a MESFET or a JFET of level 2 with `cgs` or `cgd`, or a HEMT in `.hb`, what rests on it, or the `.sens` of an `.ac`: their gate charge is a sum along a path, and these walk none | `.pss`, or a long `.tran`; a BSIM or a JFET of level 1 |
| small signals and noise about an oscillator | none yet |
| an oscillator beside tones of its own; several tones on a graphics card | none yet; the processor |
| 1/f noise in `.hbnoise`, `.pnoise`, `.ptdnoise` and `.trannoise` | `.noise`, which has it; a warning says where it is missing |
| `.disto`, `.dcmatch`, `.phasenoise`, `.stb` and other cards of ESpice | none yet |
| `.tran_noise`, `.acphasenoise`: second words for a card | `.trannoise`; `.noise`, whose `onoise_spectrum` in radians is a phase noise of `10 log10(onoise^2 / 2)` dBc/Hz |
| `.control` blocks | the cards of the deck; the block is set aside with a warning |
| OSDI files (`pre_osdi`, `.osdi`) | `.hdl` with the source, `.va` ([your own Verilog-A](5-models.md#your-own-verilog-a)) |
| events, delays and `noise_table` in a module of Verilog-A; Verilog designs (`.v`) | what a module may have stands [there](5-models.md#your-own-verilog-a) |

## Refused here, passed over there

An old deck may hold one of these. ngspice 47 runs it, without a word that something on the card is lost; here it is refused, and the fix is a word less or a pair of braces.

| Card | ngspice takes |
|---|---|
| `x1 a b inv w=4 5` | `w=4`; the 5 is dropped |
| `x1 a b inv w=2 + 2`, `w={2}*2` | `w=2`; write `w={2 + 2}` |
| `c1 a 0 1u 5` | 5 farads: the last number, not the first |
| `.tran 1n 10n uic more`, `.ac dec 5 1 1k more` | the card without its last word |
| `pulse(0 1 0 1n 1n 5n 10n 3 7 9)` | the first eight numbers; the 7 and the 9 are dropped |

Of several values on one `.param` card, `.param b=1 a=b * 2`, the second ends at its first blank in both, so `a` is 1; here a warning names what is left out. `.param a={2} + 5`, alone on its card, is the other way round: ngspice stops there, and here it is 7.

## Where this differs from ngspice

- In a formula `exp` of more than 709 is infinite here. `1/(1+exp(1000*(2-v(g))))` is right at every voltage, but `ln(1+exp(x))` and `(exp(x)-exp(-x))/(exp(x)+exp(-x))` have no answer past that, and the run says that it found none: write `max(x,0)+ln(1+exp(-abs(x)))` and `tanh(x)`. ngspice holds `exp` at 1e99, so its `ln(1+exp(x))` is 227.96 for every `x` above that, without a word.
- A resistor whose value names a voltage, only to multiply it with zero, has its thermal noise here. ngspice gives such a one none unless it says `noisy=1`. `noisy=0` takes it away in both.
- `m=` on a call multiplies the `m=` of the elements inside. ngspice replaces it.
- `m=2` on a call with coupled coils inside is two transformers side by side. ngspice halves the coils and keeps their mutual inductance, which gives twice the voltage.
- `rel=` and `abs=` of a line steer nothing: which edges ngspice follows is its own rule, by which its step can go over one that comes out of rest, 0.77 V of 1.67 in one case, or stop on corners made of rounding.
- A `T` line with `z0=` alone is refused. ngspice takes it for one of 0.25 ns without a word.
- Coupled coils that no real ones could be are refused. ngspice warns "not positive definite" and runs on, in one case to 1e62 V.
- `.option scale` applies to a BSIM4 transistor's `sa`, `sb` and `sd` as to its other lengths. ngspice does so for cards of `version` 4.5 and below, and not above, where `sa=0.28` is then 28 centimetres.
- Every BSIM4 card runs by the equations of version 4.8. On SkyWater's cards, which say 4.5, that is at most 0.4% of the current and 0.5% of the largest capacitance. Their noise, which says `tnoimod=1`, has the later law too, 3 to 8% from ngspice's at 1 GHz; `version=4.8` on the card gives ngspice the same one. A `.noise` says so.
- A level 2 transistor with `vmax` and without `nfs` carries nothing under its threshold. ngspice lets it carry up to 0.3 mA there. The deck's reader names such a card.
- A level 2 transistor with `vmax` and neither `gamma` nor `nsub` has its velocity limit at every gate voltage. ngspice gives such a one NaN or, by a rounding, one of two laws, with the limit or without. The reader names such a card.
- Three rules of a diode are those of ngspice's own source since release 47: recombination (`isr`) grows with the reverse voltage, `ibv` counts per `area`, and `m` counts once beside `w` and `l` at level 3. The reader names a card that one of them moves.
- A BSIM1 transistor, level 4, with `n0` under 200 and its gate on has a current of some microamperes that is there at once: within 1e-16 V between drain and source in ngspice, which so finds no operating point for a CMOS gate, and within 1e-7 V here, where gates have one. From a microvolt on the two currents agree to 0.5%, from 0.1 mV on to a millionth. In `.ac` and `.noise` such a transistor is all but a short where its drain and source stand at the same volts, 0.1 ohm in one case; ten microvolts on it has its resistance, 1.6 kohm. ngspice writes the slope of that place by hand. `n0=200` leaves that current out, and both agree. If a circuit of such gates ends without an operating point, `.options reltol=1e-6` finds it in most cases.
- A level 6 transistor has its small signal, its noise and its poles here. In ngspice's `.ac`, `.noise` and `.pz` it is not there at all, without a word: a stage of 10 kohm and 1 pF has the resistor's noise and its one pole. Its `.op`, `.tran` and `.sens` have it.
- A current into a node that nothing takes it out of has no operating point here, and the message names the node: 1 nA into 1 pF. ngspice answers with the volts its clock had reached after 10 us, 10 mV there, and runs on from them.
- An HFET, of level 5 or 6, carries the same current when its drain and source are exchanged. ngspice gives a reversed one the gate voltage of the wrong end; its own MESA, a transistor of the same kind, has it right. No message says so, for it depends on the voltages and not on the card.
- A MESFET of level 2 whose gate stands at its flat band, some 0.87 V, has no small signal and no transient here: the run says `NOT COMPLETE`. ngspice goes on with ten million farads at the gate, for its formula divides by a depth that is 0 there. With 10 ohms at source and drain (`rs`, `rd`) or 50 at the gate (`rg`) both programs answer, and alike to four digits.
- The noise of a BSIM1 or BSIM2 transistor, level 4 or 5, is that of its own current and slope here. ngspice takes for both the number of the place where it keeps them, siemens and amperes where there are micros, so its channel noise came out 477 times ours on a plain transistor.
- The flicker noise of a JFET or MESFET goes by the current in its channel; ngspice adds that of a conducting gate. With the gate reverse biased, as it is used, the two agree.
- HICUM's smallest noises, `ibci`, `ijbcx` and `ijsc`, have the current of `gmin` in them in ngspice, some 4e-13 V, and not here.
- Of an option named twice on one card, `.option temp=77 temp=1`, the last counts here and the first in ngspice. On two cards the last counts in both.
- `.options tnom` holds for VBIC too, and `af` is 1 where a BSIM2 card leaves it out, as ngspice's manual says; the program does neither.
- The small signal of `sqrt(x)` where `x` is exactly 0 is 0 here and 1e32 in ngspice; by hand it is infinite.
- A pulse that begins sooner than the first step of a long run ends, 1 ns after the start of 20 s for one, is run here. ngspice steps over it and says nothing: its source stands at the first value all the way.
- `.step` is ESpice's; ngspice has no such card.
- Statistical functions give their nominal value, but under an `.mc` or with `.option seed=`. Its numbers are not ngspice's, only their spread is: a run is the same on any number of threads, alone or among others.
- A `.param` with a random function is drawn once a run, so all that use it move together. ngspice draws anew at every use: with SkyWater's process variation on, two equal transistors on one chip are uncorrelated there (-0.04 over 200 runs), and a current mirror looks far worse than it is.
- `.end` does not end the deck: cards after it are read, as in ngspice.
- Results named `i(...)` exist for V, L, E and H.
- `@m1[gm]`, a value inside a device, is there for the models that name one ([test benches](8-test-benches.md)); BSIM3 and MOS levels 1, 2, 3, 6 and 9 name none. A `.save` of one that is not there says so and gives the rest.
- Under `uic` a bipolar's substrate junction starts at the volts its nodes are given. ngspice starts it at 0 V whatever they are, so a collector given 2 V falls to about 1 V in the first picosecond where the card has `cjs`.
- `@m1[gm]` is always the slope of `@m1[id]`. ngspice's strays from it by up to 1% where a BSIM4 card limits the velocity (`vtl`).
