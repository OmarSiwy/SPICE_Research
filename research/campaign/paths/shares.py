#!/usr/bin/env python3
"""The arithmetic behind the card halves that paths.tsv calls `priced`: python3 shares.py [-> shares.txt]

The loop is ../card/kernel/loop.cu on logic_10k: 23 rounds, 649 evaluations a device, 175 applications (couple-2.txt),
priced by price.py. Its launches, waits and evaluations are measured; its bytes are counted and charged at the measured
copy rate; the kernels of its solve have never been timed. So a share below is a share of a price. Where a line closes an
idea, the margin it leaves is printed as `margin`.
"""
import price

ROUNDS, EVALS, KRYLOV = 23, 649, 175
WIDTH = EVALS / ROUNDS
DEVICES = price.DEVICES
LEVELS = 490                    # of an exact L of logic_10k (matrix batch, paths.tsv, es-stale)
DGEMM = {"H100": 57e6, "A100": 17e6}      # flops a us (r4 gpu, T9, orders 2,000 to 8,000)
OPERATIONS, DIVIDES, ROOTS = 1592, 66, 15           # of the straight-line BSIM4 (10a, R5-K1); a divide is 8 slots (R4-DIV)

for card, row in price.ROWS.items():
    parts = price.loop(card, ROUNDS, EVALS, KRYLOV)
    total = sum(parts.values())
    evaluation, launch, wait = parts["evaluation"], row["launch"], row["wait"]
    slope = (row["evaluation"][-1][1] - row["evaluation"][-2][1]) / (row["evaluation"][-1][0] - row["evaluation"][-2][0]) * 1e3
    single = row["evaluation"][0][1] - {"H100": 10.2, "A100": 9.9}[card]          # one transistor, less launch and wait
    a_round = (parts["evaluation"] + parts["rounds"]) / ROUNDS
    solve = (parts["launches"] + parts["chains"] + parts["bytes"]) / ROUNDS
    say = lambda label, text: print(f"{card} {label:12} {text}")
    say("loop", f"{total / 1e3:.1f} ms; evaluation {100 * evaluation / total:.0f}% of it; a round without its solve {a_round:.0f} us, its solve {solve:.0f} us ({KRYLOV / ROUNDS:.1f} applications, {solve / (KRYLOV / ROUNDS):.0f} us each)")
    say("evaluation", f"{slope:.3f} ns a transistor more; {single:.0f} us for one alone; 5% fewer operations are {5 * evaluation / total:.1f}% of the loop at most")
    slots = OPERATIONS + 7 * (DIVIDES + ROOTS)
    say("divides", f"{8 * (DIVIDES + ROOTS)} of {slots} slots; done in half the slots they save {100 * 4 * (DIVIDES + ROOTS) / slots:.0f}% of the evaluation, {100 * 4 * (DIVIDES + ROOTS) / slots * evaluation / total:.1f}% of the loop at most")
    say("bypass", f"a share s of the evaluations skipped saves {100 * evaluation / total:.0f}% x s of the loop; one more round costs {100 * (a_round + solve) / total:.1f}%")
    say("tables", f"24 outputs from 8 corners are 1,536 bytes a transistor, {1536 / row['copy'] * 1e3:.2f} ns at the copy rate, against {slope:.2f} ns computed; a spline of 512 bytes an output {24 * 512 / row['copy'] * 1e3:.1f} ns")
    say("factor", f"{LEVELS} levels, a launch each: {LEVELS * launch / 1e3:.1f} ms a factor and {2 * LEVELS * launch / 1e3:.1f} ms a sweep down and up, against {solve / 1e3:.2f} ms for a round's whole solve: margin {LEVELS * launch / solve:.1f}x for the factor alone, {3 * LEVELS * launch / solve:.0f}x with one solve")
    say("levels", f"a factor and one solve would have to fit in {solve / launch:.0f} levels to tie; with the window's steps solved in a row, in {solve / launch / WIDTH:.1f}")
    say("enqueue", f"launches queued by the host: {(ROUNDS * 27 + KRYLOV * 7) * launch / 1e3:.1f} ms, {100 * (ROUNDS * 27 + KRYLOV * 7) * launch / total:.0f}% of the loop if no kernel outlasts them; waits {100 * (ROUNDS * 3 + KRYLOV) * wait / total:.0f}%")
    say("differences", f"a product by differences of residuals is an evaluation ({evaluation / ROUNDS:.0f} us and its sums) in place of {(28284 * 24 + 5222 * 16) * WIDTH / row['copy']:.0f} us of stored matrix: {evaluation / ROUNDS / ((28284 * 24 + 5222 * 16) * WIDTH / row['copy']):.0f}x")
    base = sum(price.loop(card, 292, 292, 2257).values())
    say("width 1", f"{base / 1e3:.0f} ms for the loop one step at a time, {base / 292:.0f} us an iteration; one solve a step at 101 steps {101 * base / 292 / 1e3:.0f} ms: margin {101 * base / 292 / total:.1f}x")
    steps = 101
    best = min((k * (steps / p + (p if k == 1 else p)), p) for k in (1,) for p in range(1, 102))
    say("parareal", f"coarse steps as dear as fine ones, one sweep: at best {best[0]:.0f} dependent steps ({best[1]} windows), {best[0] * 2.89 * base / 292 / 1e3:.0f} ms, {best[0] * 2.89 * base / 292 / total:.1f} of the loop: this alone closes nothing")
    say("dense ports", f"a dense system of 3,200 ports: {2 / 3 * 3200 ** 3 / DGEMM[card] / 1e3:.2f} ms a factor at the product's rate, times {WIDTH:.0f} steps a round {2 / 3 * 3200 ** 3 * WIDTH / DGEMM[card] / 1e3:.0f} ms, against {solve / 1e3:.2f}: margin {2 / 3 * 3200 ** 3 * WIDTH / DGEMM[card] / solve:.0f}x")
    say("explicit", f"one evaluation of all devices in a row costs {single + 5 * launch:.0f} us with four sums, before any solve with C: the loop's time is {total / (single + 5 * launch):.0f} of them")
    sweeps = 28 * 2 * 31 * launch                   # 31 levels: the shallowest solve form counted (F1, 31 to 68 on four factors)
    say("sweeps", f"exact solves through 28 steps in a row, at the 31 levels of the best inverted form: {sweeps / 1e3:.1f} ms a round; digital_pll may cost 65 ms in all and has at least 31 rounds, 2.1 ms each: margin {sweeps / 2.1e3:.1f}x")
    say("held", f"one held factor for all steps at once: {2 * 31 * launch:.0f} us of launches an application at those 31 levels, against {2 * launch:.0f} for an inverse's two products")
    mesh = 3 * 2 * 2 * 962 ** 3 * 28 / DGEMM[card]
    say("refresh", f"the inverse of one mesh of 962 nodes refreshed by three Newton-Schulz steps for 28 steps: {mesh / 1e3:.1f} ms a round at the product's rate; caravel_clocking may cost 58 ms in all and has 29 rounds, 2.0 ms each: margin {mesh / 2e3:.1f}x for one of its two meshes")
    chain = {"H100": 1.6, "A100": 2.0}[card]        # one step of a factor's chain in ESpice's kernel (ES-M0, measured)
    say("border", f"a dense border of 678 to 2,743 columns is a chain of {678 * chain / 1e3:.1f} to {2743 * chain / 1e3:.1f} ms at the {chain} us measured for a step of a card's factor, against {solve / 1e3:.2f} ms for a round's whole solve")
    say("whole call", f"ESpice's own factor of a 10,000-transistor SRAM, on this card: 7.2 to 7.4 ms on an A100 (measured), its solves 4.5 ms; a round's whole solve here is {solve / 1e3:.2f} ms")
    say("indices", f"4 bytes of index beside {24 * WIDTH:.0f} of values an entry of the product: {100 * 4 / (24 * WIDTH + 4):.1f}%")
    say("waveform", f"101 steps of 5,232 nodes home: {101 * 5232 * 8 / {'H100': 10.9e3, 'A100': 6.7e3}[card]:.0f} us pageable, {101 * 5232 * 8 / {'H100': 55e3, 'A100': 26e3}[card]:.0f} pinned: {100 * 101 * 5232 * 8 * (1 / {'H100': 10.9e3, 'A100': 6.7e3}[card] - 1 / {'H100': 55e3, 'A100': 26e3}[card]) / total:.1f}% of the loop")
    say("third plane", f"A = G + a C written by the sums saves reading two values an entry a round: {28284 * 16 * WIDTH / row['copy']:.0f} us of {a_round + solve:.0f}, {100 * 28284 * 16 * WIDTH / row['copy'] / (a_round + solve):.1f}%")
    say("mesh cg", f"2,225 Jacobi iterations are at least two launches each: {2225 * 2 * launch / 1e3:.0f} ms a solve, against one product with a held inverse")
