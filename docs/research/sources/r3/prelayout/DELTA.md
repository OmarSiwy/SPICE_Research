# DELTA: lane `prelayout`

## Facts to add or correct
- The first Newton iterate is 33-43% of evaluations and is never bypass-eligible; admitting it cuts evaluated instances a further 1.6x (analog) to 19x (chain), same steps and error (measured here, `p1_dedup.py`; ESpice census says 25-50%).
- Same-iterate duplicate device states: 96.6% (chain), 98.2% (SRAM) at bit equality; 64-83% at 1 uV on logic and ring; 0% on analog (measured here).
- An LTE-bound step's predictor misses the Newton tolerance by construction: one-iterate accept fired on 0-10% of steps (measured here).
- A cubic-spline table over three voltages meets reltol 1e-3 at 129 points per axis: 17 MB and 512 gathered bytes per output (measured here).
- Plain Newton on a deep chain overflows in its first linear solve (measured here; ESpice saw 4e17 V).

## Win-table changes
- Pre-layout single circuit, H0: "Incumbent + P1/P2 on latent decks; P3 as a mode (0.69-0.79 of predictor-Newton's evaluation cost at rho 0.37, half the factors)".
- New row "Cold operating point": **P4** on the host for all three classes (4-9 evaluations per instance against 92-1,531 or failure).
- Lower-bound row, pre-layout: "1.4-49% of instances evaluated with P1+P2; 1 + rho evaluations per step with P3".

## New or changed hooks
- Residual-only entry point returning f and q, bit-consistent with the full evaluation (P3): required, not optional.
- Instance-class id and declared determining inputs; `rep[i]` indirection in pull assembly (P2).
- Evaluation pure in the iteration index; read set declared (P1).
- Structural DC Jacobian pattern per device; sub-batch evaluation (P4).
- A7 `limit` hook: junctions only.

## New open decisions
- Does the owner's C2 ruling admit P3, whose test is reltol/vntol on a chord update of an exact residual?
- Default bypass key: bit-equal (exact class) or tolerance.
- Register P5 (all operating points) as an analysis?

## Confirmed
- Chord, Broyden, Anderson: no reliable win; the deciding number is rho.
- The quadratic predictor needs ESpice's breakpoint guard.
- Tables are gather-bound (now with numbers).
- Round 2's doubt about A7 on MOS.

## Refuted
- "Pre-layout: none; what remains is rules": P1-P4 are software and measured.
- A7 extended to MOS: fails 7 of 9 circuits.
- Linearly implicit single-solve steps as accurate: 2.2x error on logic.
- Cell isomorphism adding to device de-duplication in this class.

## Still unknown
- Everything on a production model: BSIM4 latch fields, rho for VerA's value-only family, P4 on post-layout decks with torn rails.
- P2 on H2 (low confidence it pays; measure the evaluation kernel at I and I/10 through a gather on an A100).
- P4 against ngspice's full MOS limiting (fetlim here is a simplified port).
