# Round 4, agent `references`: unreached references, two patents, one bibliography

No candidates are proposed. Every statement below carries one of these labels: **index** (a publisher-fed index or catalogue record opened this session: Crossref, Semantic Scholar, Scilit, zbMATH via the MaRDI portal, Google Books, a library catalogue, the Berkeley EECS report server), **full text** (the paper or patent text opened this session), **secondary** (another project's bibliography file), **carried** (verdict of round 3 or its audit, not re-opened here), **memory** (not verified by anyone).

## 0. Summary

1. **Dagger entries.** `REFERENCES.md` has 44 fully daggered entries and 2 partial daggers (a recalled title, a recalled volume). Of the 46 marks: **39 confirmed against an index or catalogue**, **1 corrected** (Pelgrom: pp. 1433-1439, not 1433-1440), **4 confirmed by a secondary bibliography only**, **1 confirmed by title only** (Hui and Christopoulos), **1 still unreachable** (Kundert's 1986 book chapter). None was read in full text. None looks invented.
2. **Two open conflicts from round 3 are settled.** Ho, Ruehli, Brennan is pp. 504-509 (the collection is right; the Xyce bibliography's 505 is wrong). Yeh, Abel, Smith is issue 4 (the collection is right; the preprint header's issue 3 is wrong).
3. **Audit rows 22 to 25.** GATSPI: the audit is right, the kernel range is 28-1,198x, and the smallest gain belongs to a 1.8M-gate design, not the smallest one. Börner and Güttel: confirmed in full text, but "over 10x" merges two different statements. Liang et al.: confirmed in version 2's Table 3; the current version 4 has another title. Kim, Jones, Horowitz: the 100-1,000x half is confirmed from the abstract; the "10% at 39%" half still cannot be checked.
4. **Round 2's "parallel-in-time circuit paper" is not parallel in time.** DOI 10.1007/s00034-024-02780-5 is a GPU paper on explicit integration of passive circuits.
5. **Patents, facts only.** Google Patents shows US 7,555,416 as expired for unpaid maintenance fees (lapse dated 2017-06-30) and US 8,437,988 as active with an adjusted expiration of 2031-12-10 and all three maintenance fees recorded as paid. Element-by-element comparisons are in section 3. No legal conclusion is drawn anywhere in this report.

Tool calls used: about 120, against the 90-110 allowed. The overrun bought the last eight dagger confirmations.

## 1. The dagger entries of `REFERENCES.md`

Routes that worked: Crossref's single-record endpoint by DOI, Semantic Scholar's single-record endpoint by DOI (gives volume and pages, never the issue), Scilit record pages, the EECS report server, Google Books by ISBN, one library catalogue, the MaRDI portal. Routes that failed: dblp's search endpoint, Crossref's search page and Open Library (all three refuse automated fetches), Crossref's multi-DOI filter (returned unfiltered records), OpenAlex and Google Books' JSON endpoint (client errors), and the shell (only GitHub and PyPI). Crossref was rate-limited by the fetch service for parallel requests; that limit is the fetch service's, not Crossref's.

"Issue n/s" means the index opened does not show an issue number; the collection's issue is then consistent with the pages but not itself confirmed.

| # | Entry | Status | What the index shows |
|---|---|---|---|
| 1 | Chua, Lin 1975 (book) | secondary (carried from round 3: Xyce bibliography) | Prentice-Hall, 1975 |
| 2 | Vlach, Singhal, 2nd ed., 1994 (book) | **confirmed (index)**, with a note | Google Books, ISBN 0-442-01194-6: 1994, 712 pp., in the Van Nostrand Reinhold Electrical/Computer Science and Engineering Series; the publisher field shows the successor imprint, Springer. The edition number is not shown. Xyce's "Chapman and Hall" was not found on any record opened |
| 3 | Pillage, Rohrer, Visweswariah 1995 (book) | **confirmed (index)** | Google Books, ISBN 0-07-050169-6: McGraw-Hill, 1995, 392 pp. |
| 4 | Kundert, *Designer's Guide to SPICE and Spectre*, 1995 | secondary (carried) | Year and title per Xyce's bibliography, which lists the successor imprint (Springer). "Kluwer" not verified |
| 5 | Kundert, White, Sangiovanni-Vincentelli 1990 (book) | **confirmed (index)** | TUM library record: Boston, 1990, Springer US (successor of Kluwer), series volume 94 |
| 6 | Najm 2010 (book) | secondary (carried) | Wiley, 2010 |
| 7 | Nagel, SPICE2, UCB/ERL M520, 1975 | **confirmed (index)** | EECS report server: that title and number, May 1975. The server files it as a PhD thesis |
| 8 | Hachtel, Brayton, Gustavson 1971 | **confirmed (index)** | Crossref: IEEE Trans. Circuit Theory 18(1):101-113 |
| 9 | Ward, Dutton 1978 | **confirmed (index)** | Crossref: IEEE JSSC 13(5):703-708, Oct. 1978 |
| 10 | Günther, Feldmann 1999, parts I and II | **confirmed (index)**, part I pages not shown | MaRDI (zbMATH 0923.65039): part I "Mathematical structure and index of network equations", part II "Impact of circuit configurations and parameters", Surveys on Mathematics for Industry, 1999; part II is 8(2):131-157. Part I's pages (97-129 from memory) are not on the record |
| 11 | Iwata, Takamatsu, Tischendorf (title recalled) | **confirmed (index)** | Crossref, DOI 10.1090/S0025-5718-2011-02558-5: the recalled title is exact; Math. Comp. 81(278):923-939, April 2012 |
| 12 | Pantelides 1988 | **confirmed (index)** | Crossref: SIAM J. Sci. Stat. Comput. 9(2):213-231, March 1988 |
| 13 | Mattsson, Söderlind 1993 | **confirmed (index)**, issue n/s | Semantic Scholar: SIAM J. Sci. Comput. 14, 677-692, 1993 |
| 14 | Tarjan 1972 | **confirmed (index)** | Crossref: SIAM J. Comput. 1(2):146-160, June 1972 |
| 15 | Borin, De Poli, Rocchesso 2000 | **confirmed (index)** | Crossref: IEEE Trans. Speech and Audio Processing 8(5):597-605 |
| 16 | Yeh, Abel, Smith 2010 | **confirmed (index)**; doubt resolved | Crossref: IEEE Trans. ASLP 18(4):728-737, May 2010. Issue 4 is right |
| 17 | Fettweis 1986 | **confirmed (index)**, issue n/s | Semantic Scholar: Proc. IEEE 74, 270-327 |
| 18 | van der Schaft, Jeltsema 2014 | **confirmed (index)** | Crossref: Foundations and Trends in Systems and Control 1(2-3):173-378, June 2014 |
| 19 | Katzenelson 1965 | **confirmed (index)** | Crossref: Bell System Tech. J. 44(8):1605-1620, Oct. 1965 |
| 20 | Schutt-Ainé 2001 | **confirmed (index)** | Crossref: IEEE TCAS-I 48(1):81-89 |
| 21 | Johns, Beurle 1971 | **confirmed (index)**, last page n/s | Crossref: Proc. IEE 118(9), first page 1203. The end page (1208) is not on the record |
| 22 | Hui, Christopoulos 1990 | **title only** | A repository record (CORE, from HKU Scholars Hub) carries the exact title and nothing else. Journal, volume and pages unverified. Tried: web search, CORE; the DOI is not known |
| 23 | Kuthe, Müller, Schröter 2020 | **confirmed (index)** | Semantic Scholar: IEEE J. Electron Devices Society 8, 1416-1423 |
| 24 | Melville, Trajković, Fang, Watson 1993 | **confirmed (index)** | Crossref: IEEE TCAD 12(6):861-877, June 1993 |
| 25 | Gear 1971 | **confirmed (index)**, issue n/s | Semantic Scholar: IEEE Trans. Circuit Theory 18, 89-95 (entry 8, same volume, is issue 1 at pp. 101-113) |
| 26 | Brayton, Gustavson, Hachtel 1972 | **confirmed (index)** | Crossref: Proc. IEEE 60(1):98-108 |
| 27 | Director, Rohrer 1969 | **confirmed (index)** | Crossref: IEEE Trans. Circuit Theory 16(3):318-323 |
| 28 | Rohrer, Nagel, Meyer, Weber 1971 | **confirmed (index)** | Scilit: IEEE JSSC 6(4):204-213, Aug. 1971, DOI 10.1109/JSSC.1971.1050169 |
| 29 | Hocevar, Yang, Trick, Epler 1985 | **confirmed (index)**; pages now confirmed | Crossref: IEEE TCAD 4(4):609-620, Oct. 1985 |
| 30 | Middlebrook 1975 | secondary | `references.bib` of iic-jku/analog-circuit-design: Int. J. Electronics 38(4):485-512, DOI 10.1080/00207217508920421. Publisher index not opened |
| 31 | Nakhla, Vlach 1976 | **confirmed (index)** | Crossref: IEEE Trans. Circuits and Systems 23(2):85-91, Feb. 1976 |
| 32 | Aprille, Trick 1972 | **confirmed (index)** | Crossref: Proc. IEEE 60(1):108-114 |
| 33 | Kundert 1999 | **confirmed (index)** | Crossref: IEEE JSSC 34(9):1298-1319 |
| 34 | Hajimiri, Lee 1998 | **confirmed (index)** | Crossref: IEEE JSSC 33(2):179-194 |
| 35 | Lelarasmee, Ruehli, Sangiovanni-Vincentelli 1982 | **confirmed (index)** | Crossref: IEEE TCAD 1(3):131-145, July 1982 |
| 36 | Newton, Sangiovanni-Vincentelli 1984 | **confirmed (index)** | Crossref: IEEE TCAD 3(4):308-331, Oct. 1984 |
| 37 | Rabbat, Sangiovanni-Vincentelli, Hsieh 1979 | **confirmed (index)** | Scilit: IEEE Trans. Circuits and Systems 26(9):733-741, Sept. 1979, DOI 10.1109/TCS.1979.1084693 |
| 38 | Weng, Chen, Cheng 2012 | **confirmed (index)**, issue n/s | Semantic Scholar: IEEE TCAD 31, 1180-1193 |
| 39 | Pillage, Rohrer 1990 | **confirmed (index)** | Crossref: IEEE TCAD 9(4):352-366, April 1990 |
| 40 | Feldmann, Freund 1995 | **confirmed (index)** | Crossref: IEEE TCAD 14(5):639-649, May 1995 |
| 41 | Odabasioglu, Celik, Pileggi 1998 | **confirmed (index)** | Crossref: IEEE TCAD 17(8):645-654 |
| 42 | Rewieński, White 2003 | **confirmed (index)** | Crossref: IEEE TCAD 22(2):155-170, Feb. 2003 |
| 43 | Gustavsen, Semlyen 1999 | **confirmed (index)** | Crossref: IEEE Trans. Power Delivery 14(3):1052-1061, July 1999 |
| 44 | Pelgrom, Duinmaijer, Welbers 1989 | **corrected** | Crossref: IEEE JSSC 24(5):**1433-1439**, Oct. 1989. The collection has 1433-1440. The iic-jku bibliography agrees with Crossref |
| 45 | Kundert, "Sparse matrix techniques", 1986 (chapter) | **still unreachable** | Tried: a title search (returned the Sparse 1.3 manual on netlib and nothing bibliographic); no DOI exists for it that I know. Editor, publisher and pages remain from memory |
| 46 | Chen, Ren, Wang, Yang, TPDS (volume recalled) | **confirmed (index)** | Crossref: IEEE TPDS 26(3):786-795, March 2015 |

Also checked, though not daggered: **Ho, Ruehli, Brennan 1975** is IEEE Trans. Circuits and Systems 22(6):**504-509**, June 1975 (Crossref). Round 3's conflict is closed in the collection's favour.

**Claims attached to dagger entries.** The collection attaches no number to any of them that I could find; they are cited for the method each introduced. No claim check was therefore possible or needed beyond the bibliographic one.

## 2. Sources behind headline numbers

| Source | Status now | Detail |
|---|---|---|
| Hocevar, Lightner, Trick, "A study of variance reduction techniques for estimating circuit yields" | **confirmed (index)**; content unreachable | Semantic Scholar: IEEE TCAD 2, 180-192, 1983, DOI 10.1109/TCAD.1983.1270035. The index withholds the abstract; a library catalogue record and the publisher page (round 3) served nothing. That it treats control variates is supported by the title only. No number in the research depends on it |
| Kim, Jones, Horowitz, non-Monte-Carlo mismatch | **abstract confirmed**; full text unreachable | CORE record: mismatch modelled as pseudo-noise, periodic time-varying noise analysis, three benchmarks (comparator offset, logic-path delay, oscillator frequency), about 100-1,000x against a 1,000-point Monte Carlo, valid for small variations only. The audit's second number (error past 10% at 39% mismatch) is **not checkable**: the only open copy (City, University of London) sits behind a bot wall, tried twice. Bibliographic details (TCAS-I 57(7):1746-1755, 2010) are carried from round 3; a dblp record exists (key `journals/tcas/KimJH10`, seen in search results, not opened) |
| Demir, UCB/ERL M94/39 | **confirmed (index)** | EECS report server: that title, sole author A. Demir, May 1994. The report body was not opened. The m(m+1)/2 claim rests on the ICCAD 1994 paper by Demir, Liu and Sangiovanni-Vincentelli (carried: read in round 3, audit row 10) |
| Li, Shi, DATE 2005 | carried | Audit row 7 confirmed 3.05 / 4.47 / 7.61x and 18.02x. Not re-opened |
| Carson, Higham, SISC 2018 | carried | Audit row 8 confirmed the 1e8 / 1e16 and 1e4 / 1e12 thresholds as sufficient conditions. Not re-opened |
| Benk, Denk, Waldherr 2017 | carried | Read in full in round 3 (tables not rendered). Not re-opened |
| Pothen, Alvarado 1992 | carried | Audit row 9. Not re-opened |
| Raghavan, selective inversion | **confirmed (index)**; content unread | Crossref: Parallel Processing Letters 8(1):29-40, March 1998, DOI 10.1142/S0129626498000067 |
| "Parallel-in-time circuit paper", 10.1007/s00034-024-02780-5 | **corrected** | Crossref: Doménech-Asensi and Kazmierski, "Accelerated Simulation of Passive Analog Circuits Over GPU Using Explicit Integration Methods", Circuits, Systems, and Signal Processing 43(10):6115-6131, 2024. State-space form, explicit integration with a stable-step estimate, an RLC interconnect and a MOS-C image filter, up to two orders of magnitude against a parallel SPICE (abstract). It is **not** parallel in time. The publisher page itself refused the fetch |
| Börner, Güttel, arXiv 2506.11657 | **confirmed (full text)**, wording to change | 81,174 unknowns; one pole set of degree 38 gives **19 complex shifted solves** for 31 output times over three decades, against 217 for per-time approximants (the paper calls that more than 11 times fewer; a count). Separately, the conclusion reports parallel speed-ups above 10; the figure's values are not in the text. Round 3's "over 10x faster in parallel than per-time approximants" joins the two |
| Liang et al., arXiv 2505.02977 | **confirmed (full text, v2)** | Version 2, Table 3, row `parabolic_fem`, A100: AmgX 10 iterations and 68.16 ms; the randomised factor 40 and 527.21 ms. That is one row of fifteen: AmgX is faster on 11 of the 14 rows it completes, slower on `ecology1`, `europe_osm`, `belgium_osm`, and out of memory on `com-LiveJournal`. The current version (v4, 19 Nov. 2026) is retitled "Tackling Parallelization Challenges of Randomized Preconditioners With Dependency Tracking". Round 3's "won on road and social graphs" should read "won on two of three road graphs; AmgX ran out of memory on the social graph" |
| GATSPI, arXiv 2203.06117 (DAC 2022) | **audit confirmed (full text)** | Section 4 and the conclusion give kernel 28-1,198x and application 5-680x, against one Xeon E5 core, on a Quadro GV100. Table 2: the 1k-gate adder gets 92x; the minimum, 28x, is the 1.8M-gate NVDLA at activity 0.00079; the maximum is a 2M-gate design. The abstract's 1,668x (one A100) is in no table. **"Its smallest design gets its smallest gain" is false**; gain tracks activity as much as size |
| Dong, WavePipe (1.33-2.26x) | unchanged | Not re-opened; still as the audit left it |

## 3. Patents

Everything here is what Google Patents displayed on the day of the fetch. The page itself says that the legal status it shows is an assumption and not a legal conclusion, and that no legal analysis was performed. I am not a lawyer; this section compares technical elements and draws no conclusion about infringement, validity, or whether open-source or non-commercial use changes anything. Those are questions for counsel.

### 3.1 US 7,555,416 B2

| Field | As displayed |
|---|---|
| Title | Efficient transistor-level circuit simulation |
| Inventors | Chung-Kuan Cheng; Zhengyong Zhu |
| Assignee | Original: University of California, San Diego. An assignment to The Regents of the University of California is recorded on 2007-09-20 |
| Priority | 2005-01-14 (provisional 60/644,244) |
| Filing | PCT/US2005/020369 on 2005-06-08; US application 11/777,211 on 2007-07-12, described as a continuation of the PCT application |
| Published / granted | Application US 2008/0010048 A1 on 2008-01-10; granted 2009-06-30. Also WO 2006/078302 A1 |
| Status shown | **Expired - Fee Related** |
| Legal events | 2012-12-31 fee payment, year 4. 2017-02-10 maintenance fee reminder mailed. 2017-06-30 lapse for failure to pay maintenance fees. 2017-07-31 status entry: expired for non-payment under 37 CFR 1.362. 2017-08-22 lapse recorded, effective 2017-06-30 |
| Anticipated expiration shown | 2025-06-08 |
| Claims | 21; independent: 1 (method), 10 (method), 17 (machine-readable medium) |

**Independent claims in plain language.** Claims 1 and 17: (a) represent the circuit as at least one linear network and at least one nonlinear cell that meet at an interface; (b) solve the equations of the linear network and of the nonlinear cell separately; (c) match the two solutions at the interface by iterating between the linear and nonlinear solves; (d) impose conditions on voltages and currents at linear, nonlinear and interface nodes so that the iteration converges; (e) repeat until the interface node voltages of the two stages differ by less than a tolerance; (f) read the circuit's behaviour from the converged voltages and currents. Claim 10 adds: (g) the interface is modelled as a Norton equivalent; (h) both parts are solved with Newton-Raphson. Dependent claims were not read. Round 1 read the description: linear networks by algebraic multigrid, cells by LU.

**Set beside the torn-Krylov registration (B1 and N2).**

| Claim element | B1 / N2 as described in the research | Similar | Different |
|---|---|---|---|
| (a) linear network and nonlinear cell meeting at an interface | Unknowns split into G (nodes of large purely linear meshes) and L (everything else) | Both separate large linear networks from the rest | B1 splits matrix index sets; no equivalent circuit is built. L holds devices *and* all linear elements outside the torn meshes. N2 also folds coupling capacitors into the L-block factor |
| (b) the two parts solved separately | L block refactored each Newton iteration; G block factored once in f32, or a multigrid cycle | Each part has its own factor and its own solve | In B1 the two solves are the two halves of one preconditioner application. The system actually solved is the whole Jacobian, by flexible GMRES |
| (c) interface matching by linear-nonlinear iterations | None as such. Each GMRES iteration applies the block-triangular preconditioner once | Information passes between the blocks repeatedly until a test is met; the preconditioner alone is one block Gauss-Seidel sweep | Krylov residual minimisation over the whole system, not a fixed-point exchange of sub-solutions |
| (d) conditions imposed so the iteration converges | None imposed. A fallback to a direct factor on stagnation, growth or a bad condition estimate | Both address the case where the split does not converge | Detection and fallback, not a convergence condition |
| (e) stop when interface voltages agree within a tolerance | Stop on the Krylov residual of the full system, then the ordinary Newton test | Both stop on a tolerance | Different quantity: global residual, not an interface voltage difference |
| (f) read out voltages and currents | Any simulator does | Same | None |
| (g) Norton equivalent at the interface | None. Coupling enters through the off-diagonal blocks of the exact matrix | Both carry coupling between the parts | No equivalent source or admittance is formed |
| (h) Newton-Raphson on both parts | One Newton iteration on the whole circuit | Newton is used | One global linearisation, not one per part |
| Description: multigrid for the linear network | B1 offers an aggregation-multigrid V-cycle in place of the mesh factor | Same solver family for the linear part, as an option | B1's default is a stored f32 factor |

### 3.2 US 8,437,988 B2

| Field | As displayed |
|---|---|
| Title | Method and system for processing of threshold-crossing events |
| Inventor | Gang Peter Fang |
| Assignee | Texas Instruments Inc. (original and current) |
| Priority | 2008-06-27 (provisional 61/076,334) |
| Filing | 2009-06-26, application 12/492,714 |
| Published / granted | Application US 2009/0326882 A1 on 2009-12-31; granted 2013-05-07 |
| Status shown | **Active** |
| Legal events | Fee payment year 4 (2016-10-27); maintenance fee, 8th year (2020-09-24); maintenance fee, 12th year (2024-10-23). No lapse entry |
| Adjusted expiration shown | 2031-12-10 |
| Claims | 20; independent: 1 (method), 8 (non-transitory medium), 15 (system) |

**Independent claims in plain language.** All three share five steps: (a) detect that a crossing condition was violated while the nonlinear equations at the current time point are being iterated; (b) in response, predict the time step from the previous point to the crossing; (c) project an initial guess of the solution at the crossing time; (d) refine that solution *and the crossing time step together* by solving the crossing equation jointly with the circuit's nonlinear equations as one coupled system in which the time step is an unknown; (e) output the solution and the crossing time. Dependent claims add derivatives with respect to the step, and (claims 5, 6 and their twins) a polynomial through the crossing function whose extremum signals the violation and whose root predicts the step. The description uses a second-order polynomial through the current and two previous time points.

**Set beside B5's event location** (round 2 B5, round 3 `timescales`, brief 4.7).

| Claim element | B5 as described | Similar | Different |
|---|---|---|---|
| (a) detection during the Newton iteration of the current step | A crossing is looked for on the dense-output object of an *accepted* step | Both look between the previous and current time points | B5 acts after acceptance, not inside the iteration |
| (b) predict the crossing time step | The crossing time is a root of the step's interpolant | Both get the time from a low-order polynomial in time | B5 interpolates the *solution* through the step's stage points (quadratic for TR-BDF2 in round 2, cubic Hermite in round 3's test) and evaluates the event function on it. The patent's description fits the *crossing function* through three time points |
| (c) project an initial guess at the crossing time | The interpolant evaluated at the located time | Both form a state at the crossing time by projection | In B5 that state is the answer, subject to a check; it is not the start of another nonlinear solve |
| (d) joint solve of crossing equation and circuit equations with the time step unknown | **None.** One device evaluation checks the event function and the defect at the located time; the step is truncated there. The research reports no extra solve | Both end with a state and a time that satisfy the crossing condition within a tolerance | No coupled system, no time unknown, no iteration |
| (e) output | Any simulator does | Same | None |

One gap in the research matters for this comparison: what B5 does when the check at the located time **fails** is not specified. The incumbent's reject-and-land is the natural fallback. A fallback that solved for the state and the time together would move B5 toward element (d). The brief should say which fallback is meant.

### 3.3 Other patents near registered items

A title-level search on Google Patents and Justia, one query per item. This is **not** a clearance search.

| Item | What was found | Facts as displayed |
|---|---|---|
| P2, duplicate-state device evaluation | **US 6,577,992 B1**, "Transistor level circuit simulator using hierarchical data" | Inventors Tcherniaev, Feinberg, Chan, Tuan, Deng. Original assignee Nassda; current Synopsys. Priority and filing 1999-05-07; granted 2003-06-10. Status shown: **Expired - Lifetime**, anticipated expiration 2019-05-07. Claims not reached (page truncated). Description: instances of one subcircuit share a stored evaluation when their node-voltage states are identical. P2 keys on bit-equal device state per instance of a device, without a hierarchy. Also seen by title only: US 7,373,289 "Electrical isomorphism"; US 9,348,957 "Repetitive circuit simulation" |
| S4, warped multi-time envelope | **US 6,518,742 B1**, "System and method for analyzing forced and unforced oscillators" | Inventors Narayan, Roychowdhury. Original assignees Lucent Technologies and UC San Diego. Priority and filing 1999-10-29; granted 2003-02-11. Status shown: **Expired - Fee Related**, anticipated expiration 2019-10-29. Claims not reached. Description: a warped multi-time partial differential equation with the local frequency as an unknown and a phase condition, which is the method S4 implements |
| A6, adjoint sampled noise | **US 7,650,271 B2** (application US 2007/0233444 A1), "Time-domain device noise simulator" | Seven inventors, first O'Mahony; assignee Intel. Priority and filing 2006-03-31; granted 2010-01-19. Status shown: **Expired - Fee Related** (lapse effective 2018-01-19); adjusted expiration 2027-11-20. Independent claims 1, 11, 15, 18: a random current (or voltage) source attached to each noisy device and re-drawn at update intervals during a transient. A6 injects nothing random; it makes one forward and one backward sweep. No patent on a backward sweep for noise at an instant was found by title |
| A5 / B4 subject (mismatch without Monte Carlo) | WO 2008/109337 A2, "Noise model method of predicting mismatch effects on transient circuit behaviors" | Title seen in two searches; **not opened**. By its title it matches the Kim, Jones, Horowitz pseudo-noise method, not B4's estimator |
| B4, multilevel Monte Carlo on a shared factor | Nothing whose title names multilevel Monte Carlo for circuits | Titles seen, not opened: US 8,453,102 "Hierarchical variation analysis of integrated circuits"; EP 3842984 A1 "Probabilistic simulation method of a microelectronic device"; US 2015/0339414 A1 |
| P4, operating point by strongly connected components | Nothing on point by title | Titles seen, not opened: US 6,480,816 "Circuit simulation using dynamic partitioning and on-demand evaluation"; US 2009/0012754 A1 "Automated approach to resolving artificial algebraic loops" |
| Torn-Krylov family, further leads | From US 7,555,416's "cited by" and "similar" lists, titles only | US 7,765,497 B2 "Circuit network analysis using algebraic multigrid approach" (Regents of UC; read in part in round 3); US 8,200,470 B2 (Oracle America), large RC networks; US 9,002,692 B2 (Synopsys), "Electronic circuit simulation method with adaptive iteration"; US 2007/0136044 A1 "Efficient simulation of dominantly linear circuits"; US 7,627,844 B2; US 8,260,600 B1 |

## 4. Corrected bibliography for the whole set

### 4.1 The collection (`REFERENCES.md`)

- **Dagger entries:** section 1, one row each.
- **Entries the collection marks as checked (✔):** unchanged and not re-opened, except Ho, Ruehli, Brennan (confirmed, pp. 504-509) and the two partial daggers (rows 11 and 46).
- **Edits the file needs:** Pelgrom's pages to 1433-1439. Drop "(A preprint header shows issue 3; check.)" from Yeh. Drop the recalled-title note from Iwata, and add the DOI. Chen et al. becomes IEEE TPDS 26(3):786-795, 2015, no dagger. Add the subtitles and "8(2):131-157" for part II to Günther and Feldmann. Nagel: add "PhD thesis, May 1975". Replace the dagger with a check on rows marked confirmed (index) in section 1; keep it on rows 1, 4, 6, 22, 30 and 45.

### 4.2 Rounds 1 to 3

Status vocabulary: full text / abstract / index / carried (round or audit that read it) / title only / unreachable.

**Round 1**
- Gander, Liu, Wu, Yue, Zhou, ParaDiag, arXiv 2005.09158: abstract (round 1).
- Kim, Leibowitz, Ren, Madden, IEEE TCAS-I 56(8), 2009: full text (round 1).
- Cheng, Zhu, US 7,555,416 B2: full text of the claims and legal events (this session); description (round 1).
- Wang et al., CUTh-Solver, arXiv 2606.17850: abstract (round 1).
- Demir, UCB/ERL M94/39, May 1994: index (this session). Was: title only.
- Hocevar, Lightner, Trick, IEEE TCAD 2, 180-192, 1983: index (this session). Was: title only, then unreachable.
- "Efficient tolerance analysis using control variates": title only (seen again in a search listing; authors and venue unverified).
- Kim, Jones, Horowitz, IEEE TCAS-I 57(7):1746-1755, 2010: abstract (this session); details carried from round 3. Was: could not be opened.

**Round 2**
- NVIDIA H100 page; Ootomo, Ozaki, Yokota, arXiv 2306.11975; Ozaki, Uchino, Imamura, arXiv 2504.08009; Uchino, Ozaki, Imamura, arXiv 2508.03984; Mukunoki, arXiv 2508.00441; Uchino, Ozaki, Imamura, arXiv 2603.10634; Uchino et al., arXiv 2512.08321; NVIDIA's November 2026 cuBLAS post: full or partial text (round 2), not re-opened.
- NVIDIA's October 2025 cuBLAS emulation post: carried (audit row 3: 2.3x on GB200, 13x on the Blackwell workstation card; Hopper is not mentioned there).
- Grützmacher et al., arXiv 2409.15468; Aliaga et al., arXiv 2009.12101; Anzt et al., CCPE 31(6), 2019: abstract (round 2).
- Martínek, Carson, Scheichl, arXiv 2503.05533: full text (round 3). Was: abstract.
- arXiv 2409.13313; arXiv 2412.19322; CUDA release notes: title only.
- 10.1007/s00034-024-02780-5: **corrected** to Doménech-Asensi and Kazmierski, CSSP 43(10):6115-6131, 2024; abstract (this session). Was: "a parallel-in-time circuit paper", fetch failed.
- Benk, Denk, Waldherr, J. Math. Industry 7:12, 2017: full text (round 3). Was: not opened.
- Li, Shi, DATE 2005; Carson, Higham, SISC 40(2):A817-A847, 2018: full text (round 3, audit rows 7 and 8). Was: quoted through ESpice.

**Round 3** (each lane's "Opened" list stands as that lane wrote it; only changes and audit verdicts are listed)
- Audit rows 1 to 21: carried as the audit wrote them (21 confirmed, two with a caveat on attribution).
- Audit row 22, GATSPI: full text (this session); the audit's 28-1,198x stands. `timescales` must change.
- Audit row 23, Börner, Güttel, arXiv 2506.11657v1: full text (this session). Was: not found on the abstract page.
- Audit row 24, Liang et al., arXiv 2505.02977: full text of v2 (this session). Was: not found.
- Audit row 25, Kim, Jones, Horowitz: abstract (this session). Was: unreachable.
- Audit row 26, Dong's dissertation: unchanged.
- Raghavan, Parallel Processing Letters 8(1):29-40, 1998: index (this session). Was: page blocked.
- Pothen, Alvarado, SIAM J. Sci. Stat. Comput. 13(2):645-653, 1992: carried (round 3, audit row 9).
- Pan, Reif (venue and year not on the copy read); Kozhaya, Nassif, Najm (venue not shown); Biggio et al. (venue not shown): unchanged, still unverified on those points.
- US 8,437,988: full text of claims and legal events (this session); description (round 3).
- US 6,577,992: description in part (round 3 and this session); claims not reached. US 6,518,742: description in part (this session). Was: seen, not read.
- Everything a lane listed under "Not verified (from memory)" stays there.

## 5. Headline numbers in the brief that rest on a published source

| Brief | Source | What the source says | Does the wording match? |
|---|---|---|---|
| 2.1: "of the 45 references marked † only 5 were confirmed ... 38 could not be reached" | This report, section 1 | 39 of 46 marks confirmed against an index, 1 corrected, 4 secondary, 1 title only, 1 unreachable | **No.** Replace |
| 2.5: H100 SXM, 34 TFLOPS FP64 against 67 FP32 | NVIDIA product page (round 2) | Not re-opened in rounds 3 or 4 | Carried; label it "published, round 2" |
| 2.5: Krylov on post-layout "3-18×; expect that range" | Li, Shi, DATE 2005 (audit row 7); GPSCP (abstract only) | 3.05 to 7.61x and 18.02x against SPICE3, with a successive-chord loop, against a baseline without factor replay (round 3's reading) | **Partly.** The numbers match; "expect that range" does not, since this core's baseline replays its factor. Say "3-18× against SPICE3-class baselines without replay" |
| 2.5 precision 2: "13× on a Blackwell workstation card" | NVIDIA post (audit row 3) | up to 13x | Yes |
| 2.5 precision 2: "about 1.4× on a Hopper-generation system ... order about 16,000" | Round 2's reading of the Ozaki-II papers (a GH200) | NVIDIA's post does not mention Hopper (audit). Not re-opened | Attribute it to the Ozaki-II papers, "round 2, not re-opened" |
| 2.5 precision 5: f32 preconditioner free to about 1e7 | Measured (toy). Carson and Higham give sufficient conditions near 1e8 for plain refinement | Audit row 8 | Yes, as a toy measurement |
| 2.5 depth: partitioned inverse "has not been measured on a circuit matrix" | Pothen, Alvarado 1992 (audit row 9) | 10 to 40 factors, 16 on average, eleven structural problems | Yes |
| 2.5 register 8: S4 "a published method" | Narayan, Roychowdhury, TCAS-I 50(7), 2003 (audit row 20) | Confirmed. The same method is the subject of US 6,518,742 (section 3.3) | Yes; add the patent to the prior-art paragraph |
| Win table: ensemble tails, "published" | Jonsson, Lelong, arXiv 2109.08393 (audit row 4) | 1.2e3 to 6.8e7x against a theoretical Monte Carlo count; 3.2x near 1e-3 | Yes (the brief gives no number) |
| 2.5 prior art: US 7,555,416 "in relaxation form" | Claims, this session | Iteration between separately solved linear and nonlinear parts until interface voltages agree; claim 10 adds Norton equivalents | Yes. **Add** the displayed status: expired for unpaid fees, lapse dated 2017-06-30 |
| 2.5 prior art: US 8,437,988 "quadratic event detection with a joint solve" | Claims, this session | The independent claims recite detection, a predicted step, a projected guess and a joint solve with the step as an unknown. The quadratic is in dependent claims and the description | **Reword**: "event detection followed by a joint solve for the state and the crossing time (the quadratic is in dependent claims)". **Add** the displayed status: active, adjusted expiration 2031-12-10 |

Numbers in section 2.2 to 2.4 of the brief are ESpice's, Gompute's or VerA's own and rest on no published source. GATSPI, Börner and Güttel, and Liang et al. are not quoted in the brief; their corrections apply to `timescales` and `crossfield`.

## Experiments

| Script | What it measures | Key numbers | Run time |
|---|---|---|---|
| `scripts/bibgrep2.py` (after round 3's `bibgrep.py`) | Finds the target references in bibliography files fetched from GitHub (OpenModelica, siconos, pyMOR, Modelica specification, iic-jku/analog-circuit-design) and in round 3's Xyce, PETSc and SUNDIALS files | 17 hits, of which 6 new: Pelgrom with pp. 1433-1439, Middlebrook with DOI, Nagel, Tian et al., Pantelides with DOI, Gustavsen and Semlyen with DOI | under 1 s |

No numerical experiment belongs to this lane.

## Sources

**Opened this session**
- Crossref single records (api.crossref.org/works/DOI) for: 10.1137/0909014, 10.1109/TCT.1971.1083223, 10.1109/PROC.1972.8562, 10.1109/PROC.1972.8563, 10.1109/TCT.1969.1082965, 10.1109/JSSC.1978.1051123, 10.1109/JSSC.1989.572629, 10.1109/4.658619, 10.1109/4.782091, 10.1109/TCS.1976.1084181, 10.1109/TCS.1975.1084079, 10.1109/TCAD.1982.1270004, 10.1109/TCAD.1984.1270089, 10.1109/43.45867, 10.1109/43.384428, 10.1109/43.712097, 10.1109/61.772353, 10.1109/81.903190, 10.1109/TCAD.2002.806601, 10.1109/43.229761, 10.1137/0201010, 10.1109/TASL.2009.2033978, 10.1109/TPDS.2014.2312199, 10.1142/S0129626498000067, 10.1002/j.1538-7305.1965.tb04195.x, 10.1049/piee.1971.0217, 10.1007/s00034-024-02780-5, 10.1109/89.861380, 10.1561/2600000002, 10.1109/TCAD.1985.1270161, 10.1090/S0025-5718-2011-02558-5. Many were served from the fetch service's stored copies dated September to December 2026.
- Semantic Scholar single records for: 10.1109/TCAD.1983.1270035, 10.1109/TCAD.2012.2189396, 10.1109/PROC.1986.13458, 10.1137/0914043, 10.1109/TCT.1971.1083221, 10.1109/JEDS.2020.3023165.
- Scilit records for Rohrer et al. 1971 and Rabbat et al. 1979.
- www2.eecs.berkeley.edu/Pubs/TechRpts/1975/9602.html and /1994/2565.html.
- books.google.com by ISBN 0442011946 and 0070501696; search.ub.tum.de record DE-604.BV045187357; portal.mardi4nfdi.de Publication:1288813; core.ac.uk/works/4409014 and /display/37960085.
- arxiv.org/pdf/2506.11657; arxiv.org/abs/2505.02977 and /pdf/2505.02977v2; arxiv.org/abs/2203.06117 and ar5iv.arxiv.org/html/2203.06117.
- patents.google.com: US7555416 and US8437988 (both halves of each page), US6577992 and US6518742 (first 100,000 characters), US20070233444.
- GitHub bibliography files named under Experiments.

**Seen in search results, not opened**
- dblp record `journals/tcas/KimJH10`; researchr and bohrium records; the Plymouth research-portal page for Kim et al.; the EECS PDF of M94/39; arXiv 1811.07658; the patents listed as "titles seen" in section 3.3; US 4,386,403.

**Wrong guesses, recorded so nobody repeats them**
- 10.1109/JSSC.1971.1050170 is Lindholm, Director, Bowler (pp. 213-222), not Rohrer et al. 10.1109/TCS.1979.1084697 is Liniger (pp. 755-762), not Rabbat et al. 10.1090/S0025-5718-2011-02501-3 is not Iwata et al.

**Not verified**
- Rows 1, 4, 6 and 30 of section 1 beyond a secondary bibliography; row 22 beyond its title; row 45 entirely.
- Issue numbers of rows 13, 17, 25, 38 and of Hocevar, Lightner, Trick; the last page of row 21; the pages of part I of row 10.
- The content of Hocevar, Lightner and Trick; the body of Demir's report; the content of Raghavan's paper.
- "Error past 10% at 39% mismatch" in Kim, Jones, Horowitz.
- The dependent claims of US 7,555,416; all claims of US 6,577,992 and US 6,518,742; every patent listed by title only.
- Any patent record at the USPTO or Justia: only Google Patents was opened, and its status fields are its own assumptions.
- Every source this report marks "carried".
