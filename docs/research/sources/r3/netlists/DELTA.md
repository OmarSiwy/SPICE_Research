# DELTA: lane `netlists` (round 3)

## Facts to add or correct
- Counting method validated: re-implemented `gen.py` decks give n within 1 and F within -3% to +18% of ESpice's records, all eight BSIM4 decks (measured here against ESpice-measured).
- Real sky130 extraction (caravel SPEF + DEF + transistor-level cells; device values synthetic) is far thicker than any synthetic deck. F/n under nested dissection: 1,225 (4k unknowns), 5,717 (RAM128, 153k), 57,465 (housekeeping, 126k); Sandia ASIC_100k 3,722 (measured here).
- Section 2.5 item 3, "widest front 160-300": replace with 615-2,200 on real matrices; 67-99% of F in columns >= 256 wide.
- "Post-layout depth 291-517 columns": replace with 1,085-2,974 columns (120-408 fundamental supernodes) at 100k-150k unknowns.
- "Post-layout work 232-455x nnz(A)": real is 179x, 813x, 7,985x.
- Real power grids (BeGAN, 108k and 280k nodes): F/n 79 and 392, widest 97 and 240, condition number 1.3e6-1.6e6 at DC; default aggregation AMG costs 220-410 direct solves per solve.

## Win-table changes
- Post-layout single run, H0/H1: B1 is about 2x on real designs (was 15-48x). Replace by "N3 on logic designs (37-67x on housekeeping), N2 elsewhere (3-7x), nested-dissection direct as fallback"; counts, tolerance class.
- Post-layout ensembles: B2's "46x per lane" becomes 2.0-2.7x with B1's block.
- Thick blocks on every class: nested dissection, not AMD (0.49-0.68 of AMD's flops).

## New or changed hooks
- Coupling capacitors as their own element class.
- Device contract: gate-charge stamps separable from channel stamps (a mask).
- Strongly-connected-component blocks on a masked pattern; batched small dense LU; level-scheduled block substitution.
- Krylov cost model must include orthogonalisation (g^2 n).
- Drop the mesh-factor ladder: refactor the mesh per step-size change (0.15% of a full factor).
- Planner features: F/nnz(L+U) against 2g+4 (ESpice's rule; 92-348 on real matrices).

## New open decisions
- Register N2 and N3 beside B1, or N3 only with B1/N2 as its fallbacks.
- B3 moves from hook to candidate on thick decks, unless N2/N3 remove the wide fronts first.

## Confirmed
- f32 mesh factor costs no extra iteration (six data sets).
- Nested dissection shortens the column chain everywhere (0.12-0.79 of AMD's).
- ESpice's 2g+4 rule predicts every win and loss measured here.

## Refuted
- B1's kill test: fails the 0.3 fill limit on housekeeping (0.48), RAM128 (0.35), ESpice sram replica (0.36); fails the 15-iteration limit on RAM128 (18; 36 under stress).
- "A V-cycle replaces the mesh factor at 1.3-1.6x the work."
- "The supply mesh makes post-layout thick": non-mesh pivots hold 69-81% of the flops.

## Still unknown
- Iteration counts with real BSIM Jacobians (RAM128 shows state sensitivity).
- Designs over 163k transistors; top-level grids; real RC power grids (SRAM-PG, IBM: unreachable).
- Any time measurement; any GPU measurement of N3 or B3.
