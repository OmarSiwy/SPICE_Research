# What this core asks of a Verilog-A compiler

The core compiles nothing for a model. It links a library that exports, for each model and for each kernel of it, the C symbols of `src/device/model/abi.zig`; `docs/model_abi.h` is the same in C. A compiler that writes those symbols takes the place of today's, and nothing of the core changes.

**A deck's own module** (`.hdl`, docs/DECISIONS.md NL47) is made a library while the program runs, by VerA alone, without Zig (ML26): `--emit=core --shared --values --messages --target-cpu=<the program's own processor, in LLVM's words>`, one run and one file with the same symbols, and with `--error-format=short`, whose lines go to the user. A second run, `--dump=amir`, is for what the program leaves out without a word. `src/text/reader/brought.zig` is the one place that does it.

**The build runs it itself** (docs/DECISIONS.md ML18, ML19): `core-models` beside `build.zig`, which git does not know, is its program or a link to it, and `-Dcore-models=<program>` names another. Today's is VerA at commit 1875f488 of https://github.com/Scouren/VerA (ML24, ML25), behind its release 0.30.3, an input of `flake.nix`: `nix develop` links it there, `nix build .#core-models -o core-models` does without the shell, and GitHub's checks take it so. Without Nix it is built by its README; the packages up to 0.30.3 write version 14 of the interface, which this core does not read, and the build says so in a sentence. A new commit goes into the lock once its texts were compared with the last judged ones, or judged again.

## 1. What is delivered

A program that the build runs so (`build/models.zig`, `writtenBy`), every run with `-w`, `--emit=core` and `--depfile=<file>`, the rule of make that names what it read, and `-o <text>`:

| What | Its arguments |
|---|---|
| a model | `--name=<model> <source>`; a variant of a source also `-D<macro>` |
| the values it names of itself | `--values -DINSIDE --name=<model> <source>`; one that names none has an empty list |
| a kernel | `--shape=<shape> <source>` |
| its image for a card | `--gpu=nvptx64 --shape=<shape> <source>`, and `--gpu=amdgcn` |

A shape is text: `model`, `kernel`, `reference` and `units` or `flags`, then its cards, each `card`, a line for each number that the simulator says (`gmin`, `temperature`, `tnom`, `reltol`) and `p <parameter> <value>` for each of the card's own.

1. **LLVM IR as text, whose object has these symbols alone:** `vera_v15_<model>__<entry>`, `<model>` the name of the file. Hidden is everything else. No `malloc`, no thread, no file, no global that is written, no constructor, no library beside `libm`, and rather not even that (point 4 of section 3). Every entry may be called by many threads at once.
2. **The object of a model's own values apart** (`names`, `values`), so that no entry of a run carries them.
3. **Zig's own LLVM compiles it.** A user of this project has `pip install ziglang` and nothing else, and that has an LLVM inside: `zig cc -target <any> -O3 -c model.ll` (Zig 0.17.1: LLVM 22.1.8). So the compiler writes IR that this LLVM reads, without a target triple or a data layout of its own, and Zig is pinned as it is today. Tried on 30 December 2026 with a toy of four lanes: x86-64 Linux from glibc 2.17, 64-bit ARM, Windows, and an NVIDIA card by `-target nvptx64-cuda-none -march=sm_80 -S`. AMD's cards are not tried. Vectors are `<2 x double>`, `<4 x double>`, `<8 x double>`, which every target splits as it must.
4. **The same input gives the same bytes,** on any machine, in any folder: no path, no date. A file of dependencies (`-MD` or the like) names every include. Exit code 0 or not; what is not supported is refused by its name and line, never left out in silence.
5. **Time:** all 59 files of `models/` are built in every fresh checkout. Writing BSIM4 takes today's compiler 1.7 s; that is the measure.

## 2. The entries

`docs/model_abi.h` has the types; the comments of `abi.zig` are the full text and hold where this page is shorter.

| Entry | Promise |
|---|---|
| `layout` | Counts and lists as constant data. Terminals first, then internal unknowns, at most 64. `outputs` is the order that `linearize` writes in: `f` a row, `g` a row and column, `q` a charge site, `c` a site and column. Only entries that can be nonzero |
| `initialize`, `set`, `instance` | A card is `word_count` doubles and no pointer: it is copied by `memcpy`, compared, kept in files. Names in any case |
| `finish` | Defaults that depend on others, ranges, checks, everything that hangs on the card and temperature alone. A finished card finished again is the same words. A card at which the model calls `$fatal`, `$error` or `$finish` with every unknown at 0 is out of range |
| `prepare` | What a finished card decides of the model's own `linearize`, `linearize_static`, `limit` and `accept`, once, into `card[word_count + 1 ..]`; `prepared_words` counts the card, the word between and what it fills. The word between is the core's: it says which kernel serves the card, and a kernel's table stands in the same place. The core calls it after every `finish` of a card that no kernel serves |
| `value`, `same` | A parameter as the model uses it; whether two finished cards hold the same values, whichever of them were given: what the set-up has read of the flags is in the values |
| fields `$abstime`, `$static`, `$analysis` | Instance fields of a model that asks for one of them, behind `mfactor`. `$static` is 1 by default, and there an `idt(x, ic)` is `ic`; the core writes 0 where time moves: in a transient, `.ac`, `.noise`, `.sp`, `.pz` and every period, not in `.op`, `.dc`, `.tf` and `.sens`. `$analysis` is 3 (`dc`) by default; the core writes 4 (`tran`) in a transient, in a period and in what stands on one, 5 (`ac`) in `.ac`, `.sp`, `.pz` and an alternating `.sens`, 6 (`noise`) in `.noise`, and the same at the operating point of each, which is then solved once for each that has another answer. So `analysis()` answers as LRM table 4-22 has it, but for `nodeset`, which the core says nowhere. `$abstime` it writes in a transient for a module that a deck brought (`.hdl`, docs/DECISIONS.md NL47), and refuses such a one where a period or a noise in time would need it; no deck reaches a model of the build that asks |
| `set_simparam` | What the simulator says of itself, before `finish`, also on a finished card: `$temperature`, `gmin`, `tnom`, `reltol` and what else a model asks by `$simparam`; status 1 where it does not ask |
| `collapse` | For each unknown the one that it merges into by this card, a bit for each that is held at ground. Structure is never fixed when the library is built: a card that switches a resistance off merges, and does not ask for another library |
| `dc_pattern` | For each row the unknowns that its current depends on at DC with this card. A gate without leakage has an empty row: the core finds gates by it |
| `linearize`, `linearize_static` | A range of elements over columns (`Chunk`): inputs are the unknowns, the instance fields, the committed state; outputs those of the layout, times the instance's `mfactor`. With `iterate`: `f + g (iterate - x)`. `linearize_static` is right in `f` and `g` |
| `limit` | The limited point, one value an unknown, from the iterate and the point before (`$limit`: `pnjlim`, `fetlim`, `limvds`, `steplim`, and the pairs that a MOS transistor limits by its mode, `fetlimds` and `pnjlimds`); may write over its own input. The limits of one device have to give one point: those of a MOS transistor run as one ladder from the source, the gate and bulk by the leg that conducts, `limvds` on the channel, the other leg following. Two limits that no point meets: the first in the source holds, and the compiler names the other. Only what the `$limit` calls read is worked out: it runs before every evaluation |
| `seed` | The point a cold start begins at, for the unknowns of `seeds` |
| `constant` of the layout | 1 where, for any fixed values of the card and of the instance fields, every output is its value at zero plus the partials times the unknowns, nothing is remembered and no returned flag hangs on the unknowns. The core evaluates such a model once and again when it writes a field, and takes a circuit of such models alone for linear. So time may enter, as in a source's waveform; a jump of a current at a voltage, or a `$fatal` there, may not. A 0 too many costs: a power grid of 2.5 million nodes took 39 s for 3.8, for its sources did not say it |
| `copies` of the layout | 1 where one instance with an `mfactor` of m is m side by side, its inner unknowns too: equal parts of a circuit fold by it, and the core takes its word. Of what it shows it says nothing: an output variable that reads `$mfactor`, as PSP103's `sqrtsff` does, is that of all m |
| `remembers` of the layout | Who reads the state: 0 none, 1 no output of `linearize`, 2 charges alone, 3 a current, or the compiler cannot tell. An analysis that walks no path refuses 2 and 3, each by its name; `build/properties.zig` has a line for MEXTRAM, of which somebody has shown more (`aside`) |
| `rejects` of the layout | 1 where `linearize` can return the flag 4 for `$discontinuity(-1)`: this iterate is no solution. Where Newton would be satisfied the core asks each device of such a model once more, alone, for the word of flags is one a chunk (`run.rejected`), and goes on in the lanes that say so |
| `no_small_signal` of the layout | 1 for a filter in z: `.ac`, `.noise`, `.sp`, `.pz` and every period are refused by the model's name |
| `watches`, `delays`, `jumped` of the layout | What a model waits for in time. No entry for it is read yet (`watch`, `noise_knots`, `say`: VerA's `docs/core.md`): a model that has any is refused where time moves |
| `return_row` of the layout | The unknown that most of the source's `ddt` contributions name second, before any merge; 255 where none does or two are named as often. A MOS model's inner source: its charge is minus the others' sum, and ngspice bounds the step by the others alone. A charge that is staged as its node's sum does not say it. A kernel has it by its own numbers |
| `bounding_states` of the layout | The states that are themselves the argument of a `ddt`, where there are three: Meyer's charges of the old MOS levels, of a model and of its kernels. The time step is bounded by each of them, which a row's sum hides |
| `accept` | The state after an accepted point. State moves here and nowhere else: a rejected step leaves no trace |
| `noise` | The generators in the order of the source: those of one name are told apart by it. A density a generator, a flicker one's at 1 Hz, then the exponents. One source in several rows keeps its signs (`first`). A table over frequency (`kind` 2 and 3) has its factor here and its knots in `noise_knots`, which the core does not read yet: a run names it as left out, as it does the ones in `omitted`, whose file cannot be read |
| `names`, `values` | Operating-point values by name, currents and charges of all `mfactor` devices together. A text has none yet: the build gives such a model an empty list, and a deck that asks for one of its values is told that there is none |

## 3. What must hold

1. **Currents and charges are the source's,** to 1e-12 of themselves; partials are the exact slopes of what is computed, through `ddx`, functions, limits and `if`. A partial that is wrong is not seen in an answer, only in iterations: test it.
2. **One element, one set of bits:** the same at every `width`, wherever a range is cut, on any number of threads. A last piece of a vector is filled, not computed another way.
3. **IEEE and nothing faster:** no fast-math, no contraction that is not written; the same bits on any x86-64 with the same instruction set asked for.
4. **`exp`, `log`, `pow`, `sinh`, `tanh`, `atan` are the library's own,** within 1.1 ulp, in vectors of 2, 4 and 8 with the bits of one alone. The machine's `libm` differs from machine to machine, and so would our answers.
5. **No NaN and no overflow** for unknowns up to 1e3 V in either sense: the exponentials go on as straight lines, and so do their slopes. A root at 0 has the slope 0, for every circuit begins at 0 V.
6. **What the card decides is decided once for all elements of a call:** a branch, a loop's end or an index that hangs on the card, on constants and on counters made of them stays a branch, an end, an index, also where several elements are computed at once. A model may be a program that stands in its card (`models/bsource.va`), and masks then work out every operation for each (ML21: 2.7 times the instructions).
7. **No time in a model:** `ddt` is a charge or a flux handed out, the core integrates. What a model waits for it says by `watch`, and its state moves in `accept` alone; `$abstime` is an input if a model reads it.

## 4. Kernels: the speed

`linearize` of a whole model is right and slow. What a run spends its time in is a **kernel**: the model as one straight line for a *shape*, a few finished cards that agree on their switches.

- **In:** the source and the shape's cards as text (`build/shapes.zig`). **Out:** the entries that evaluate, over the unknowns that the shape leaves free, and `example` and `admit`.
- **`admit(card, table)`** takes every decision and every folded number anew for the card it is given, and answers no where one differs. A kernel may refuse a card it could serve; it may never serve one it was not made for. **A decision is what changes the arithmetic that the bias meets.** What the set-up chooses between two numbers (a clamp of a binned parameter, `exp` or its limit, a value given or by default) goes into the table: a shape of one card serves every width.
- **`table`** holds what depends on the card alone. `mixed` gives it by lane, so that four transistors of four cards share a vector.
- **The reference** (`reference`, `floating`): the source terminal has no column and no row where the others' sum gives it.
- **With `units`,** zeros and ones of the cards are folded as well.
- **To beat, by our own bench on one core of a Ryzen 9 3950X:** BSIM4's kernel at width 8, BSIM-CMG's on ASAP7's cards at 2,645 operations, 27 exponentials and 24 logarithms a point. At most 1.00 of today's time to be taken in; a FinFET run spends a half to two thirds of its time there, so 0.8 would be felt.
- **For a card:** `window`, one transistor at one step: limit, evaluate, carry back, for `nvptx64` and `amdgcn`, from the same text as the host's kernel and with its bits; partials in single precision. The image is a text of its own, `card/<kernel>_window.ll`: a whole module for `nvptx64` with one entry, `<kernel>_window`, that takes `Window` by value and computes element `ctaid.x * 128 + tid.x`; everything inlined, for a call goes through memory; no contraction that is not written. It names no processor: `-Dcuda-arch` does.
- **The build believes no image:** it runs each on the host first, thread by thread, beside the `window` of its kernel, and stops where a bit differs (`build/image_check.zig`). So a model, a kernel and an image of different makings never meet in a program: a kernel does not link with a model that it was not made of, and an image without its kernel's bits is none.
- **For AMD's cards** the same as `card-amdgcn/<kernel>_window.ll`: an `amdgpu_kernel` for `amdgcn-amd-amdhsa` with `Window` as its one parameter, a struct, the element from the work group's number and the item's in it. The build makes a code object of it for `-Dhip-arch` and holds it to the same bits on the host; none has run on such a card. A folder that lacks one of them gives a build without AMD's images, which says so and takes no AMD card.

## 5. The versions

**Version 15, which the core speaks since 1 January 2027** (ML24), agreed with VerA's maker: `limits_by_card` gave its byte to `copies`, a byte of padding became `remembers`, and behind version 14's record stand `unknown_names`, `watches`, `delays`, `jumped`, `no_small_signal` and `rejects`. `$analysis` is new, and kinds 2 and 3 of a noise. VerA's `runtime/vams_core.h` is the same in C; `abi.zig` holds the place of every field of it at compile time. A library of another version does not link; the build says it before, in a sentence, and the core looks at the record before the first card.

**Version 14,** since 30 December 2026:

1. **The evaluating entries return a word of flags** : a `$fatal` or `$finish` was met; a point was limited. That an output is no number it does not say, for Newton's test and the step control find it, and the look cost a kernel up to a fifth of its time. While a run goes on nobody reads it, for outputs of NaN end a solve by themselves; where a point failed, each device is evaluated once more and the first that raises `$fatal` is named (DECISIONS ML15). Of VerA's entries a model's own `linearize` alone raises it. `$finish` and `$stop` do nothing.
2. **`set_simparam(card, name, name_len, value)`** in place of `set_gmin`: `gmin`, `tnom`, `temp`, `reltol` and what else a model asks by `$simparam`. A parameter whose default is a `$simparam` (31 lines of `models/`) is filled by `finish` where nobody set it, and set by the simulator before.
3. **A status `structure`** from `finish`, beside `out of range`: the card asks for a structure that this library does not hold. It is a way to tell the truth on the road; the aim stays that no card of a real kit meets it.
4. **What the compiler can prove** and `build/properties.zig` said by hand: whether `mfactor` copies side by side are the same as `mfactor` devices; whether a state remembers a charge or something else. In version 15 the record says both.

## 6. The order, and how each step is judged

| Step | Models | Done when |
|---|---|---|
| 1 | `resistor`, `diode`, the controlled sources, `ideal_switch`, `mos1` | they link in place of VerA's; `zig build test` passes; 200 random cards and biases within 1e-12 of VerA's, slopes included |
| 2 | `bsim4va`, `psp103`, `bsimcmg`, then all 59 | the 1,097 decks of the corpus, 0 worse, and the noise and operating values |
| 3 | kernels of `build/shapes.zig` | `admit` refuses what VerA's refuses or serves it with the model's bits; at most 1.00 of the time |
| 4 | `window` for a card | the bits of the host's kernel on an RTX 3070: done for NVIDIA's, 17 kernels (ML17); AMD's have the bits on a processor and have run on no card |
