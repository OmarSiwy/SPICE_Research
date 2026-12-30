# What this core asks of a Verilog-A compiler

The core compiles nothing for a model. It links a library that exports, for each model and for each kernel of it, the C symbols of `src/vera/abi.zig`; `docs/model_abi.h` is the same in C. A compiler that writes those symbols itself replaces VerA and the 1,560 lines of `src/vera/` beside `abi.zig` that map VerA's output onto them. Nothing else of the core changes.

## 1. What is delivered

One command a model, for instance `<compiler> --emit=core --name=bsim4va -o bsim4va.o models/bsim4va.va`:

1. **An object, or C source for one, with these symbols alone:** `vera_v13_<model>__<entry>`. Hidden is everything else. No `malloc`, no thread, no file, no global that is written, no constructor, no library beside `libm`, and rather not even that (point 4 of section 3). Every entry may be called by many threads at once.
2. **The object of a model's own values apart** (`names`, `values`), so that no entry of a run carries them.
3. **Who builds it:** a user of this project has `pip install ziglang` and nothing else. So either C11 that `zig cc` compiles for any target (GNU vector extensions are fine), or prebuilt archives a target, pinned by hash. The first is wanted: it serves every processor, glibc 2.17 to today, and a graphics card from one text. An LLVM of a certain version on the user's machine is not possible.
4. **The same input gives the same bytes,** on any machine, in any folder: no path, no date. A file of dependencies (`-MD` or the like) names every include. Exit code 0 or not; what is not supported is refused by its name and line, never left out in silence.
5. **Time:** all 59 files of `models/` are built in every fresh checkout. Writing BSIM4 takes today's compiler 1.7 s; that is the measure.

## 2. The entries

`docs/model_abi.h` has the types; the comments of `abi.zig` are the full text and hold where this page is shorter.

| Entry | Promise |
|---|---|
| `layout` | Counts and lists as constant data. Terminals first, then internal unknowns, at most 64. `outputs` is the order that `linearize` writes in: `f` a row, `g` a row and column, `q` a charge site, `c` a site and column. Only entries that can be nonzero |
| `initialize`, `set`, `instance` | A card is `word_count` doubles and no pointer: it is copied by `memcpy`, compared, kept in files. Names in any case |
| `finish` | Defaults that depend on others, ranges, checks, everything that hangs on the card and temperature alone. A finished card finished again is the same words |
| `value`, `same`, `set_gmin` | A parameter as set or derived; whether two cards are one; the simulator's `gmin` |
| `collapse` | For each unknown the one that it merges into by this card, a bit for each that is held at ground. Structure is never fixed when the library is built: a card that switches a resistance off merges, and does not ask for another library |
| `dc_pattern` | For each row the unknowns that its current depends on at DC with this card. A gate without leakage has an empty row: the core finds gates by it |
| `linearize`, `linearize_static` | A range of elements over columns (`Chunk`): inputs are the unknowns, the instance fields, the committed state; outputs those of the layout, times the instance's `mfactor`. With `iterate`: `f + g (iterate - x)`. `linearize_static` is right in `f` and `g` |
| `limit` | The limited point from the iterate and the point before (`$limit`, `pnjlim`, `fetlim`); may write over its own input |
| `seed` | The point a cold start begins at, for the unknowns of `seeds` |
| `accept` | The state after an accepted point. State moves here and nowhere else: a rejected step leaves no trace |
| `noise` | A density a generator, a flicker one's at 1 Hz, then the exponents. One source in several rows keeps its signs (`first`). A table over frequency is listed in `omitted` |
| `names`, `values` | Operating-point values by name, currents and charges of all `mfactor` devices together |

## 3. What must hold

1. **Currents and charges are the source's,** to 1e-12 of themselves; partials are the exact slopes of what is computed, through `ddx`, functions, limits and `if`. A partial that is wrong is not seen in an answer, only in iterations: test it.
2. **One element, one set of bits:** the same at every `width`, wherever a range is cut, on any number of threads. A last piece of a vector is filled, not computed another way.
3. **IEEE and nothing faster:** no fast-math, no contraction that is not written; the same bits on any x86-64 with the same instruction set asked for.
4. **`exp`, `log`, `pow`, `sinh`, `tanh`, `atan` are the library's own,** within 1.1 ulp, in vectors of 2, 4 and 8 with the bits of one alone. The machine's `libm` differs from machine to machine, and so would our answers.
5. **No NaN and no overflow** for unknowns up to 1e3 V in either sense: the exponentials go on as straight lines, and so do their slopes.
6. **No time in a model:** `ddt` is a charge or a flux handed out, the core integrates. `idt`, `absdelay`, `laplace_*`, `transition` and events are refused by name for now; `$abstime` is an input if a model reads it.

## 4. Kernels: the speed

`linearize` of a whole model is right and slow. What a run spends its time in is a **kernel**: the model as one straight line for a *shape*, a few finished cards that agree on their switches.

- **In:** the source and the shape's cards as text (`build/shapes.zig`). **Out:** the entries that evaluate, over the unknowns that the shape leaves free, and `example` and `admit`.
- **`admit(card, table)`** takes every decision and every folded number anew for the card it is given, and answers no where one differs. A kernel may refuse a card it could serve; it may never serve one it was not made for.
- **`table`** holds what depends on the card alone. `mixed` gives it by lane, so that four transistors of four cards share a vector.
- **The reference** (`reference`, `floating`): the source terminal has no column and no row where the others' sum gives it.
- **With `units`,** zeros and ones of the cards are folded as well.
- **To beat, by our own bench on one core of a Ryzen 9 3950X:** BSIM4's kernel at width 8, BSIM-CMG's on ASAP7's cards at 2,645 operations, 27 exponentials and 24 logarithms a point. At most 1.00 of today's time to be taken in; a FinFET run spends a half to two thirds of its time there, so 0.8 would be felt.
- **For a card:** `window`, one transistor at one step: limit, evaluate, carry back, for `nvptx64` and `amdgcn`, from the same text as the host's kernel and with its bits; partials in single precision.

## 5. Two wishes, not in version 13

What the core is told by hand today (`build/properties.zig`) a compiler can prove: whether `mfactor` copies side by side are the same as `mfactor` devices; whether a state remembers a charge or something else. As two more fields of `layout` they would end two hand-written lists. Version 14, once 13 runs.

## 6. The order, and how each step is judged

| Step | Models | Done when |
|---|---|---|
| 1 | `resistor`, `diode`, the controlled sources, `ideal_switch`, `mos1` | they link in place of VerA's; `zig build test` passes; 200 random cards and biases within 1e-12 of VerA's, slopes included |
| 2 | `bsim4va`, `psp103`, `bsimcmg`, then all 59 | the 1,097 decks of the corpus, 0 worse, and the noise and operating values |
| 3 | kernels of `build/shapes.zig` | `admit` refuses what VerA's refuses or serves it with the model's bits; at most 1.00 of the time |
| 4 | `window` for a card | the bits of the host's kernel on an RTX 3070 |

The core stays able to link VerA's library until step 3 is through: both export the same symbols, so a build takes one or the other a model.
