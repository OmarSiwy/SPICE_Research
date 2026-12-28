# The final measurement: how to run it, and what it holds

`final.py` runs and judges, `final.sh` holds the cores and calls it, `before.py` makes what needs no clock. `look.py` lays both programs' waveforms over each other at every node, `results.py` writes `docs/paper/results.md` and the lines of `docs/paper/numbers.tsv`, `check.py` works their numbers out again by code of its own, `test.py` checks the first two and `before.py` without a simulator.

**It ran on 28 December 2026, 00:47 to 06:41,** by the programs of 7040abab: every row once, then once more each headline that was not decided or not compared. The record is `final.jsonl.xz` here (`$W/final/final.jsonl`), what the eye saw is `looks.txt`, the pictures are `$W/final/look/*.png`. The results are on `docs/paper/results.md` and nowhere else.

    python3 -B results.py page > ../../docs/paper/results.md;  python3 -B check.py     # after any change of the record: exit 0, or it names the number

**What it did not get.** Piece 3 of `all` ended with exit 1 at 04:37 and is void: `final.py` wrote the program's copy over the file of the turn before, which the kernel still held as running. Mended (`fresh`), and not run again. To fill the gap, on a quiet machine (the other pieces took 5 to 27 minutes):

    cd $W/final && python3 -B $F/final.py run all 3 8;  python3 -B $F/final.py verdict "piece 3" "exit $?"     # F = this folder; hold cores 0 to 7 as final.sh does

It brings back 20 circuits, and by the 12 that had finished the medians will fall (`results.md`, "What the void piece hides").

## Running it again

`W` = `spice-work/claude/work`.

**1. The program**, from `main`; if the border of 8,000 devices moved (KR12), `few` in `final.py` moves with it:

    $W/build/busy.sh python3 -m ziglang build programs -Dmodels=all --prefix $W/bin/final
    $W/build/busy.sh python3 -m ziglang build vs-driver -Doptimize=ReleaseFast -Dmodels=all --prefix $W/bin/final
    git rev-parse HEAD > $W/bin/final/commit;  python3 -B final.py read;  python3 -B final.py read all

`ENGINE` in `results.py` and the commit in `check.py` name the program whose lines count.

**2. The rows**, one call each, `bash final.sh <row>`. It moves our own builds off cores 0 to 7 and halts nobody. All of them in one detached script, `$W/final/rows.sh`. Minutes as they took on 28 December, the first pass; on a machine that others disturb a row takes up to five times as long, for a turn is asked four times before it is given up:

| Order | Row | Minutes | | Order | Row | Minutes |
|---|---|---|---|---|---|---|
| 1 | `asap7_4000_right` | 39, disturbed; 14 | | 8 | `logic_10k_awake` | 4 |
| 2 | `logic_10k` | 8, disturbed; 4 | | 9 | `pll_settled` | 3 |
| 3 | `drawn_10k_2ns` | 44, disturbed; 13 | | 10 | `grid_1m` | 16 |
| 4 | `asap7_4000` | 10 | | 11 | `ibmpg6` | 15 |
| 5 | `asap7_1000_right` | 5 | | 12 | `layout_rw` | 28 |
| 6 | `asap7_1000` | 4 | | 13 | `all` | 87 |
| 7 | `drawn_10k` | 7 | | 14 | `pll` | 5 |

**3. What is read off.** `bash final.sh table` prints it; a row counts by its last run. Not to be quoted: NOT DECIDED (without that word and its spread), NOT COMPARED, FAILED, OURS IS WRONG, OTHER BYTES, VOID. Four cores are never held against ngspice on one: a setting on four threads must have a turn that counts, and none without such a turn may have run faster.
The FinFETs: the `_right` row is the headline, the plain one stands beside it with "both 3.7% late" (delay at 5 ps a step).
`layout_rw` has no ngspice of its own: that is `night/n1.json` and `n1b.json`, whole runs on one core each beside other work, 27 December: 7,795 s as it comes, 8,208 s with `bypass=1`; the first is the one to quote, and never as a ratio of more cores than one. **`n703` is a race**: ngspice itself decides it two ways.

**4. Before a row counts.**
- `pll` is judged by the coverage table's two careful runs, one from each program's start: `before.py careful pll` made one by both, and they lie 1.2% apart, for the starts differ.
- `typed.json` is of ad266708 but for `finfet_sram.tran`, `digital_pll_use.tran`, `logic_1k_psp.tran` and `gan_half_bridge.tran`, which were asked again by 7040abab; the last three do not end.
- Careful runs that stand and agree within 0.05%: every headline but `pll` and `layout_rw`, which gets none, and `finfet_sram.tran`.
- Held-out circuits are timed and never opened; the table marks them, and those seen from outside.
