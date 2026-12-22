# DELTA from `sources`

Rows: REPORT.md §1.

## Facts to add or correct

Corrections:

1. §2.2: `development` is not "everything in `main`". Different frontend; 206k lines against 132k. [src] (row 3)
2. §2.5, H2 post-layout: "1.5–4.5×" is ESpice's model of evaluation plus today's AMD-ordered device LU, not nested dissection. 08:144, 05:141-152 [E-model] (row 46)
3. §2.2: block low-rank is 0.13–0.20 of dense flops (0.19–0.26 is bytes), with 8–11 GMRES iterations. blr note [E-meas] (row 21)
4. §2.5: "1.4× its floor" is the evaluation phase on thick-factor decks, not pre-layout. 09:396-401 [E-est] (row 47)
5. §2.2: device-LU bars are n ≥ 10,000 and (F ≥ 50M or (F/n ≥ 500 and F ≥ 5M)). Host LU share is "at least" 50–76%. (rows 13, 15)
6. §2.2 closed list: three items come from TODO Part B, not 07. "One-solve linear steps" must not close ESpice's exact C3. (rows 24, 25)
7. §2.4: `batch_ok` falls to any pinned lane, not only `ddx()`; add `batch_lead`, `batch_inst`. Validation is opt-in. The digital device has its own engine; its D2A bridge stamps inside Newton. [src] (rows 40–43, 55)
8. §2.3: `Context.info()` is in abd75e4's source, undocumented there. "Arguments unchecked" holds for raw kernels only. (rows 30, 31)
9. §4.9: ESpice omits FLOP rates on purpose; they "would mis-price" the LU. 08:327-336 (row 59)
10. §4.10: `placement.tsv` passes ties within the margin and has `known` misses. (row 60)

Additions:

- Owner's ruling: no accuracy number of the simulator's own. 14:68-72 applies it to an f32 factor's guard, and records that f32 with refinement lost 2–32%. [E-meas]
- More closed ideas: C2, C5 (lane-scale solve), N6, level-structure nested dissection (116× fill). [E-meas]
- On Zig 0.18, loops calling `g.math` still do not vectorize. Gompute main SKILL.md [src]
- A2 and A3 are frontend specs; `core/design.zig` and `plan.zig` are the circuit-input contract. [src]

## Win-table changes

H2 post-layout: label 1.5–4.5× "today's ordering, ESpice's model"; nested dissection on a card is unmodelled.

## New or changed hooks

- Sort a model batch by VerA's 16-bit `region` signature before vector evaluation: 1.8–3.5 runs per batch unsorted, 1.06–1.30 sorted.
- Lane independence: 15 §7's six rules.
- A staging cell is written and reduced by one worker (18% of cycles otherwise).
- Charges once per accepted step (three times today).

## New open decisions

- Does decision 6.2 also lift "no accuracy number of the simulator's own"? B1's GMRES tolerance and guard need it.
- Adopt "nothing is CPU-only" and "no environment variable chooses"?

## Confirmed

Commit ids, versions, Gompute's overhead figures, the H2 rule's numbers, mixed-signal and TR-BDF2 counts.

## Refuted

Rows 3, 21, 46.

## Still unknown

Branch ancestry; the H100 figures; whether `ddx` is the only pin on BSIM4.
