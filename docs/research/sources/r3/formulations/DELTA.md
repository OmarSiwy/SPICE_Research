# DELTA: lane `formulations`

## Facts to add or correct

- Under nested dissection the two solves have 582 / 1,034 levels (11k / 34k unknowns); with inverted supernodes and dense bottom blocks of 32 they take 70 / 94 product steps, +20–24% entries. Measured here (`f3_direct_depth.py`).
- B1 as specified costs 1,420 / 2,307 dependent steps per Newton iteration; with F1, 460 / 547. Measured here (`f2_depth.py`).
- Warm-started Newton-Schulz inverts the root front (k = 150 / 253) in 2–6 iterations, at 4.2–4.8x the factor's arithmetic. Measured here, root front only.
- Tableau: 4.7–6.0x factor work, 800x worse conditioning; loop form 3.4x; Newton iterates identical. Measured here (`f1_forms.py`, `f1b_mona.py`).
- MONA's index claims hold numerically (2→1, 1→0). Measured here.
- 2,000-stage chain: depth 3,001 (minimum degree), 41 (nested dissection) at 2.8x work. Measured here.

## Win-table changes

- Post-layout single run, H2: still a tie, both entries with F1: B1 + F1 (258 / 313 steps at 1e-6) or direct + F1 + F2 (238 / 310).
- Post-layout depth row: best challenger 238 / 310 steps against 873 / 1,551; 4.3x above the 3h tree bound.

## New or changed hooks

- F1: supernode table and level sets from the symbolic phase; solve kernel as a level loop of dense block products. Rounding class.
- F2: front store persisting across Newton iterations; per-front residual check, pivoting fallback. H2 only.
- F3: all-product B1 (batched per-cell inverses, local f32 mesh inverse). Not registered.
- F4: per-block nodal-companion form for inductive meshes; branch current as device state; factor ladder of ratio 4.

## New open decisions

- May the planner pick F1 (rounding class) by default on H1 and H2? Default: yes.
- "Mesh factor once per topology" for inductive meshes? Default: no, once per factor of 4 in step size.

## Confirmed

- Charge/flux MNA as the only registered technique.
- B7, extended to chain-like pre-layout decks.
- Round 2's H2 tie between B1 and direct, once both use F1.

## Refuted

- "Nothing shortens the chain": F1 cuts it 2.4–4.2x, F1 + F2 up to 5.0x.
- Product-shaped replacement of one block's solve (FSAI, ISAI, multigrid): 10–98 outer iterations against 4; never shorter.
- Flat tearing (17–1,128x) and port reduction (1.15x) as formulations.
- "A good solver collapses the tableau to MNA", under general orderings.

## Still unknown

- Every H2 time. Settling measurements on an A100: solve time, panel sweep against inverted-block products (F1); refactor of the ten widest fronts, Newton-Schulz against pivoting (F2).
- F2 end to end, with inexact children.
- Supernodal height on 3D-like meshes (+6.7 per doubling here).
- Whether F4's inverse inductance matrix stays sparse with mutuals.
