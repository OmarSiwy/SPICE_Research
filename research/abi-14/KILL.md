# Lines written before the runs that decide (30 December 2026)

Models as LLVM IR text from another compiler, beside VerA's (`-Dcore-models=<folder>`).

| What | Line |
|---|---|
| The nine linear models (`resistor`, `capacitor`, `inductor`, `kinduc`, `vccs`, `vcvs`, `cccs`, `ccvs`, `ideal_switch`) | the same bytes in every answer |
| The larger ones | answers within a tenth of Newton's tolerance of VerA's; accepted steps within 2% |
| Time | no model over 1.02 of VerA's time an evaluation; one that is stays VerA's until it is mended |
| Without the option | every answer's bytes and the ledger as on dc8d92ba |

How it is judged: operating points against the fixtures from ngspice, whole decks with `.op`, `.dc`, `.ac`, `.noise`, `.tran`, FinFET decks, 1 and 8 threads;
the clock in pairs on a named group of cores, instructions beside it. What differs goes to `differences.md` with a deck.
