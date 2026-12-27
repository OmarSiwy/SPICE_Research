# The final measurement: how to run it

`final.py` runs and judges, `final.sh` holds the cores and calls it, `before.py` makes what needs no clock, `test.py` checks all three without a simulator. State of 27 December 2026. **`final.sh` itself has not been run yet**: begin with `asap7_1000`, two minutes, and look at its table first.

**1. The program**, from `main` with `start-at-once` in it (KR12; if its border of 8,000 devices moved, `few` in `final.py` moves with it), in this repository, `W` = `spice-work/claude/work`:

    $W/build/busy.sh python3 -m ziglang build programs -Dmodels=all --prefix $W/bin/final
    $W/build/busy.sh python3 -m ziglang build vs-driver -Doptimize=ReleaseFast -Dmodels=all --prefix $W/bin/final
    git rev-parse HEAD > $W/bin/final/commit;  python3 -B final.py read;  python3 -B final.py read all

**2. The rows**, one call each, `bash final.sh <row>`, when cores 0 to 7 are free (`$W/build/used/0` and `1` gone). It moves our own builds off them and halts nobody. Minutes at the most, by old records, without repeats; those that decide the most first:

| Order | Row | Minutes | | Order | Row | Minutes |
|---|---|---|---|---|---|---|
| 1 | `asap7_4000_right` | 8 | | 8 | `logic_10k_awake` | 2 |
| 2 | `logic_10k` | 4 | | 9 | `pll_settled` | 3 |
| 3 | `drawn_10k_2ns` | 22 | | 10 | `grid_1m` | 13 |
| 4 | `asap7_4000` | 8 | | 11 | `ibmpg6` | 14 |
| 5 | `asap7_1000_right` | 2 | | 12 | `layout_rw` | 38 |
| 6 | `asap7_1000` | 2 | | 13 | `all` | 60 |
| 7 | `drawn_10k` | 8 | | last | `pll` | 6 |

The 8 and 2 minutes of the `_right` rows are those of the plain ones: at half the step they take some 1.5 times as long. `grid_1m`, `ibmpg6` and `layout_rw` read more than the caches hold, which others share: they may stay NOT DECIDED.

**3. What is read off.** `bash final.sh table` prints it from `$W/final/final.jsonl`; a row counts by its last run. Per row: the ratios of `typed`, `t1` and `t4` with ngspice's fastest right setting named, the processors' seconds beside, each side's error and one delay against the careful run, the models of both sides.
Not to be quoted: a row that says NOT DECIDED (run it again), NOT COMPARED, FAILED, OURS IS WRONG, OTHER BYTES, VOID. The numbers go into `docs/paper/numbers.tsv` with commit and spread. The FinFETs: the `_right` row is the headline, the plain one stands beside it with "both 3.4% late" (delay at 5 ps a step).
`layout_rw` has no ngspice of its own: that is `night/n1.json` and `n1b.json` here, whole runs on one core each beside other work, 27 December: **7,795 s as it comes, 8,208 s with `bypass=1`**; the first is the one to quote.
Their waveforms: `$W/final/night/n1/n.raw` and `n1b/n.raw`. Of the 37 nodes kept 36 agree between the two to 45 mV and 8.5 ps. **`n703` is a race**: up at 2.58 ns in both, down at 17.15 ns in the one and at 6.80 ns in the other. So ngspice is no judge of that node: say which way ours goes, hold the other 36 against it, and the paper names it.

**4. Before a row counts.**
- `pll` (`digital_pll`) waits for `let-go`; it is judged by the coverage table's careful runs, `before.py careful pll` makes one by both programs.
- `finfet_sram.tran` wants `python3 -B before.py careful finfet_sram.tran` (its deck with one text for both is `$W/final/decks/finfet_sram.tran.cir`); without it the row in `all` is held against another release.
- `typed.json` is of ad266708. For `all` take `finfet_sram.tran`, `digital_pll_use.tran` and `logic_1k_psp.tran` out of it and run `python3 -B before.py typed`: it asks what is missing.
- Careful runs that stand and agree within 0.05%: every headline but `pll` and `layout_rw`, which gets none.
- Held-out circuits are timed and never opened; the table marks them, and those seen from outside.
