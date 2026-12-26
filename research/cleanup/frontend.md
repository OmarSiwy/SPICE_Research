# For the cleanup: `src/frontend`, `research/frontend`

By reading and by searching for callers in `src`, `tests`, `tools`, `bench`, `research` and `build`, 25 December 2026, on batch-74 with `coils-held`. **Nothing was tried; lines are estimates**, code lines without comments and tests. The ground has 7,926 of them in 37 files. A helper read all of them; the rows of sections 1 and 2 and most of the traps were looked at again here, and (r) marks what only the helper read.

A script found no public name without a user, no block of four lines twice and no field of a table that nobody reads, but for two of section 1. So there is little to take out, and what there is lies in small things done several times. The reader's size is what it reads: 27 kinds of dot card and the elements of `docs/frontend/reference.md`.

## 1. What can go

*Nothing is lost by these: 128 lines.*

| What | Where | Lines | What shows that it is safe | Recommendation |
|---|---|---|---|---|
| `catch` with "refused: use this instead", four lines each | thirteen times: `elaborate` (5), `options` (2), `calls`, `ladder`, `line`, `coupling`, `walk`, `session` | 33 | one function of `notes.zig`; in each the value is a constant or what stands there already. Not `elaborate.zig` where a formula is read and `measure.list`: code behind them must be passed over | yes |
| `refuse(evaluator, code, place, ...)`, the same body | nine files: `line`, `cards`, `options`, `passes`, `source`, `session`, `spectra`, `passive`, `periodic` | 27 | word for word but for `passes`, whose code is always `.form`; a method of `Evaluator`, which has one for `.expression` | yes |
| A `peek` for its side effect and then `place()` | seventeen times in nine files | 11 | one method of `Cursor`. Only where the `peek` is there: a `place()` alone may stand on the line before | yes |
| Name of a limit, a list without its LEVEL, a list with one parameter more, a key's spelling cut by hand | `cards.zig` (4 places), `elaborate.zig` (1) | 14 | `passive.isIn`, `std.mem.concat` and `Files.wordAt` do it; the last differs for a key with a comment glued to it, where it is the right one | yes |
| The analyses among the kinds of card, listed twice | `session.asksAny`, `asksMore` | 9 | the lists differ in `.scatter`, which counts for the first alone. The switch stays exhaustive, once | yes |
| `.pss`'s count of points beside `count`; a word looked at by saving the cursor | `periodic.zig` | 9 | the same test, code and sentence; `count` needs its type as a parameter | yes |
| Four settings copied into `Surroundings` for one caller; the chain of frames counted, filled and tied | `passive.zig` with `elaborate.zig`; `walk.condition` | 12 | `behaviour.zig` takes the elaborator as it is; one loop from the inner body outwards ties them | yes |
| The cursor behind a card's first words | nine places | 4 | one method of `Files` | yes |
| `v(x)` in small letters; fourteen options in a loop; `zero_celsius`; two loops over one list; `Variant.frame` and `outline.Model.scope`, never read | `spectra`, `measure`, `answers`, `options`, `elaborate`, `place`, `outline` | 9 | read side by side; the two fields have no reader | yes |
| Fourteen functions of a formula mapped to their own names | `formula.zig` | 11 | the names of the two enums are the same but for four | **no**: a new code with a builtin's name would be taken without a word, and the table is what one reads |
| `walk`, which is `walkWithin` with nothing given | `walk.zig` | 3 | one caller in `src`, five in tests | no: it would touch five tests for three lines |

The last two are not in the sum.

*Done on the way, on `reader-finds`:* the search for a warning's repeat that could never find one (8), and the names of ground in one place for three.

*Not code of the library: 362 lines.* `research/frontend/prototype.zig` is the first form of the reader. No build and no script knows it; `docs/FRONTEND.md`, its verdict (15a), two rows of `ideas.tsv` and a README name it, and quote its times. **Recommendation: yes**, the times stay where they are quoted.

**Done, 26 December 2026** (`clean-reader`): the rows marked yes, and the prototype: 102 of the 9,216 code lines of `src/frontend`, tests not counted. The four settings, the chain of frames and the two unread fields had gone already, with other branches; what `spectra` and `measure` make of `v(x)` goes with the one reader of an output, section 4. `measure.list` keeps its `catch`: what stands behind it must be passed over.

## 2. What needs the owner's word

Each takes a row of docs/OPTIMIZATIONS.md with it or weakens it.

| What | Lines | What is known | Recommendation |
|---|---|---|---|
| Paths halved in the search for a loop of coils (`starts.zig`); a table asked whether it is empty before it is asked (`files.zig`) | 2 | the first runs after a failed run alone; the library asks the second itself | go |
| `digit` instead of the library's; the text of a file on 64 bytes, which only its first piece is | 3 | the same truth table; no number for either | go, the first after a look at the machine code |
| Powers of ten in a table (`number.zig`) | 8 | C's `pow` gives the same bits, held by a test. What it costs on a deck of a million numbers is not measured | stay until it is |
| Reading by four workers from 2 MB on (`template.zig`, `files.zig`) | some 40, a guess | since 25 December it reaches a user: a mesh of 330 by 330 in 72 ms for 95, SkyWater's kit in 14.6 for 16.7 | stay |
| Cards prepared side by side; a body once a value set; limits of bins; names as their own keys; marks of words by 64 bytes | 200 and more, a guess | their rows, and `logic_10k` read in 1.0 to 1.6 ms | stay |

**Done, 26 December 2026** (`reader-approved`): the halved paths and `digit`, 5 lines; reading takes the same instructions, to nine in 41 million. Two stay, by what they cost. The question whether the table is empty: without it 11 instructions more a card, 0.8% of reading a row of 30,000 resistors and 1.0% of as many coils. The text on 64 bytes: 0.997 to 1.014 of the time without it, and no line saved.

## 3. The traps

*Alike and not the same:*

- **`evaluator.frame = frame` in `calls.zig` and for a function's body, where `enter` seems meant.** `enter` stops watching what is asked of the caller; a variant would then be shared by callers who differ (NL3).
- **Two readers of expressions, `expression.zig` and `measure.zig`.** The second writes operations over results that are not there yet. A `param=` there takes the power of the size and a `par()` that of a source, as ngspice does.
- **Five readers of `v(a,b)`:** see section 4.
- **`harmonicsOf` in `spectra.zig` and in `periodic.zig`** scale before and after the magnitude, so the last bits differ, and `.four` is held to ngspice's printed digits (NL18).
- **`cursor.zig` and `index.zig` cut the same words by two ways** on purpose: a test holds one against the other.
- **`knowsModel` and `isModel`:** the first follows who calls, the second where a card is written (r).
- **`skipValue` and `skipUnbroken`:** the first goes over a word such as `uic`, which is then gone unseen (NL29).

*Superfluous and not:*

- **`"ifhwws"` in `extent.zig`:** the `w` twice, for a W has two nodes of the reader's own. `extent.zig` and `place.zig` must count alike.
- **A second loop for `.temp` in `options.zig`:** it wins over `.option temp` wherever the two stand (NL30). **The word taken before the `or`** there: the loop has no end without.
- **`What.call` in `dice.zig`** is passed by nobody, and its number is hashed with the others: renumbered, every Monte Carlo draws anew.
- **`depth += 1` around a function's body:** without it calls nest twice as deep on the stack (r).
- **`Elaborator.put` walks over R, C and L and does nothing:** a name found there must not reach the refusal at its end.
- **`.pss`'s first number is read and dropped** (`periodic.card`): `toneOf` had it before there was a circuit.

## 4. Architecture: three proposals

1. **One reader of an output.** `v(a,b)` and `i(x)` are read in `measure`, `session`, `spectra`, `answers` and `expression`, each with rules of its own: which names are ground, whether two equal nodes are refused, whether a bare name counts. That is how `v(a,gnd)` came to find nothing in three of them. One function gives the letter and the two names, and each caller makes of them what it needs. Some 25 lines go, and the refusals become one sentence. *It changes* what is said of a wrong output, so it is no free row. **Recommendation: yes, first of the three.**
2. **A transient's card read once.** Its step and end are worked out in `options`, `session`, `spectra` and `measure`, by the cursor each time. One table of the deck's transients, made with the options: 12 lines, and a place where the next word of `.tran` is added once. **Recommendation: yes, with the next change to `.tran`.**
3. **`answers.zig` in two.** It collects the runs, and it cuts, joins and turns the columns of a result, which `naming`, `periodic` and `ports` do as well. The columns' part, 120 lines, belongs beside `naming.picked`; one way to add a column would then do for four, some 20 lines less. *Not checked* how far the four agree. **Recommendation: yes, but as a move first and a merge after.**

**Done, 26 December 2026** (`one-output`): 1 and 3. *One reader of an output:* `plots.outputNames` reads the two names for a measurement, a spectrum and the analyses, `plots.columnOf` makes the column's name; 5 lines and not 25, for `expression` reads keys into a formula and `.save` any number of names, and both kept their own. A wrong output is told in one sentence. *`answers.zig` in two:* what a deck saves is `saved.zig`, what cuts and turns a plot `plots.zig`. Nothing was merged behind the move: `join` puts a scale before one point, `withInside` hangs columns behind every point, `parted` sums squares by element, and the three have no line in common.

**Files with two owners:** `behaviour.zig` holds sources by formula, and the noise of plain resistors with the impedance of ports; `starts.zig` where a circuit starts, and the search for a loop of coils after a failed run; `root.zig` the deck, and the printing of results; `cards.zig` evaluates cards and knows facts of single models, whose like stand in `models.zig`.

**The order to read in:** `names`, `number`, `cursor`, `index`, `files`; `outline`, `walk`; `template`; `expression`, `builtin`, `formula`; `elaborate` with `passive`, `source`, `cards`, `models`, `calls`; `extent`, `place`; then `options`, `passes`, `session`; `runs`, `answers`, `naming`; `measure`, `spectra`, `periodic`, `ports` last.

**Since the count, for the cleanup:** a W has an ammeter and a node of its own (`placer.putSources`, `Placed.lead`), and `Variant.inner` has the same once for each element whose current a formula follows. A W on that node needs neither, and several W on one source share it. Some ten lines, a guess. It changes the matrix of every deck with a W. *Judge:* the decks with a W, the same to 1e-12, and the count of their unknowns.

## 5. The sum

| | Lines |
|---|---|
| Nothing lost | 128, and 362 of a program nobody builds |
| With the owner's word, recommended | 5 |
| Architecture | 57, by the three proposals |

**190 of 7,926, 2%.** The reader is not where a cleanup gains lines. What reading it brought was faults: a bin's limit kept for the wrong call, ground unknown in three places, a warning lost (all in `reader-finds`, with tests).
