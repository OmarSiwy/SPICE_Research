# Lines written before the runs that decide (31 December 2026)

A card's images from another compiler's LLVM IR texts (`-Dcore-models=<folder>`, its `card/<kernel>_window.ll`), beside today's from VerA's kernels.
The card is an RTX 3070, the processor of the images `sm_75` in both.

| What | Line |
|---|---|
| Without the option | every PTX and AMD image, the library and `circuit-spice` byte for byte those of d37882d1 |
| The suites of a card (`tests/card_oracle.zig`, `tests/card_window.zig`, `tests/finfet.zig`) in a build with the texts, ReleaseFast, the card in view | green, and none skipped that runs without the option but for a model that is not among the texts |
| The card's bits | those of the text kernel's `window` on the host, every image, `cells`, `partials`, `last` and `limited` |
| The same image run on the host, thread by thread | the bits of that kernel's `window`; an image of another kernel or another state of the texts stops the build |
| Whole runs (`logic_10k`, `sram_10k`, `digital_pll_use`, `caravel_clocking_use`, a FinFET layout, a chain) on the card | the same accepted steps as with today's images, and answers at most 0.1 of Newton's tolerance (`reltol` x value + `vntol`) apart at every printed point |
| The time of a run on the card | at most 1.02 of today's, the median of pairs in turns; a pair during which another program computed on the card or the group of cores does not count, and is marked |
| The build | seconds and bytes, told; no line |
| The three shapes that have no image today (`diode_bare`, `gummel_poon_npn_bare`, `gummel_poon_pnp_bare`) | taken only if a circuit's run on the card takes at most 0.95 of its time without them; else not built |

A miss is written down as a miss.
