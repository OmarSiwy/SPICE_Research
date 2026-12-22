# DELTA, agent `references`

Labels: index = publisher-fed index or catalogue opened this session; full text = opened this session.

## Facts to add or correct
- **2.1.** Replace "of the 45 references marked † only 5 were confirmed … 38 could not be reached" with: "of 46 dagger marks, 39 are confirmed against an index, 1 is corrected, 4 rest on a secondary bibliography, 1 on its title, 1 is unreachable; none was read in full" (index).
- **Pelgrom 1989** is pp. 1433-1439, not 1433-1440 (index).
- **2.5 prior art.** Google Patents shows US 7,555,416 as "Expired - Fee Related" (lapse for unpaid maintenance fees dated 2017-06-30) and US 8,437,988 as "Active", adjusted expiration 2031-12-10, three maintenance fees paid. The page calls its status an assumption, not a legal conclusion (full text).
- **2.5 prior art.** Reword 8,437,988 to "event detection followed by a joint solve for the state and the crossing time"; the quadratic is in dependent claims.
- **2.5 prior art.** Add US 6,518,742 (warped multi-time method, near S4) and US 6,577,992 (shared evaluation at identical states, near P2); both shown expired.
- **2.5.** "3-18×; expect that range" becomes "3-18× against SPICE3-class baselines without factor replay" (carried from round 3).
- **2.5 precision 2.** Attribute "1.4× on Hopper" to the Ozaki-II papers (round 2), not NVIDIA's post.
- **Round 2's parallel-in-time paper** (10.1007/s00034-024-02780-5) is a GPU explicit-integration paper (index).

## Win-table changes
None.

## New or changed hooks
None.

## New open decisions
- B5: state the fallback when the check at a located event fails (reject and land, or a solve with time as an unknown). It decides how close B5 sits to US 8,437,988's joint-solve element.

## Confirmed
- 39 dagger marks: Vlach, Pillage (book), Kundert-White, Nagel, Hachtel, Ward, Günther, Iwata, Pantelides, Mattsson, Tarjan, Borin, Yeh (issue 4), Fettweis, van der Schaft, Katzenelson, Schutt-Ainé, Johns, Kuthe, Melville, Gear, Brayton, Director, Rohrer, Hocevar 1985, Nakhla, Aprille, Kundert 1999, Hajimiri, Lelarasmee, Newton, Rabbat, Weng, Pillage-Rohrer, Feldmann, Odabasioglu, Rewieński, Gustavsen, Chen (TPDS 26(3):786-795).
- Ho, Ruehli, Brennan: pp. 504-509.
- Newly indexed: Hocevar-Lightner-Trick 1983; Demir M94/39; Raghavan 1998.
- Audit row 22: GATSPI's kernel range is 28-1,198x.
- Liang et al.: 10 iterations, 68 ms against 40, 527 ms (v2 Table 3; one row of fifteen).
- Börner, Güttel: 19 complex solves at 81,174 unknowns.
- Kim, Jones, Horowitz: about 100-1,000x against a 1,000-point Monte Carlo (abstract).

## Refuted
- `timescales`: "92-1,198x" and "its smallest design gets its smallest gain". The 28x minimum is a 1.8M-gate design.
- `crossfield`: "over 10x faster in parallel than per-time approximants" joins an 11x solve count with a separate parallel speed-up.
- Xyce's bibliography on Ho et al. (505-509).

## Still unknown
- Kundert's 1986 chapter; Hui-Christopoulos beyond its title; Chua-Lin, Najm, Kundert 1995, Middlebrook beyond a secondary bibliography.
- Kim et al.: "error past 10% at 39% mismatch". Content of Hocevar-Lightner-Trick. Dong's WavePipe figures.
- Dependent claims of 7,555,416; all claims of 6,577,992 and 6,518,742. Only Google Patents was opened; no clearance search.
