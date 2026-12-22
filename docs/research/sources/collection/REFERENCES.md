# References

**How to read the marks.**

- ✔ bibliographic details were seen in a source opened while preparing this collection (publisher page, arXiv, dblp, an official manual, or the research report that preceded it).
- † a standard citation given from memory. Volume, issue and pages should be checked against the publisher before being quoted elsewhere.

Performance figures quoted anywhere in this collection are the cited authors' own measurements.

## Textbooks

- † Chua & Lin, *Computer-Aided Analysis of Electronic Circuits: Algorithms and Computational Techniques*, Prentice-Hall, 1975.
- † Vlach & Singhal, *Computer Methods for Circuit Analysis and Design*, 2nd ed., Van Nostrand Reinhold, 1994.
- † Pillage, Rohrer & Visweswariah, *Electronic Circuit and System Simulation Methods*, McGraw-Hill, 1995.
- † Kundert, *The Designer's Guide to SPICE and Spectre*, Kluwer, 1995.
- † Kundert, White & Sangiovanni-Vincentelli, *Steady-State Methods for Simulating Analog and Microwave Circuits*, Kluwer, 1990.
- † Najm, *Circuit Simulation*, Wiley, 2010.
- ✔ Lamour, März & Tischendorf, *Differential-Algebraic Equations: A Projector Based Analysis*, Springer, 2013.
- ✔ Acary, Bonnefon & Brogliato, *Nonsmooth Modeling and Simulation for Switched Circuits*, Lecture Notes in Electrical Engineering 69, Springer, 2011.

## Formulations

**Nodal, MNA, tableau**
- † Nagel, *SPICE2: A Computer Program to Simulate Semiconductor Circuits*, Memorandum UCB/ERL M520, 1975.
- ✔ Ho, Ruehli & Brennan, "The modified nodal approach to network analysis," *IEEE Trans. Circuits and Systems* 22(6):504–509, 1975.
- † Hachtel, Brayton & Gustavson, "The sparse tableau approach to network analysis and design," *IEEE Trans. Circuit Theory* 18(1):101–113, 1971.

**Charge/flux form**
- † Ward & Dutton, "A charge-oriented model for MOS transistor capacitances," *IEEE J. Solid-State Circuits* 13(5):703–708, 1978.
- † Günther & Feldmann, "CAD-based electric-circuit modeling in industry I, II," *Surveys on Mathematics for Industry* 8, 1999.
- ✔ Xyce Users' Guide (DAE formulation $F = \dot q + j - b$). https://xyce.sandia.gov/files/xyce/Xyce_Users_Guide_7.9.pdf
- ✔ Keiter et al., *Xyce Parallel Electronic Simulator: Mathematical Formulation*, SAND2004-2283. https://xyce.sandia.gov/files/xyce/Xyce_Math_Formulation.pdf

**Index, hybrid analysis, MONA**
- ✔ Estévez Schwarz & Tischendorf, "Structural analysis of electric circuits and consequences for MNA," *Int. J. Circuit Theory and Applications* 28(2):131–162, 2000.
- ✔ Günther & Feldmann, "The DAE-index in electric circuit simulation," *Mathematics and Computers in Simulation* 39:573–582, 1995.
- ✔ Takamatsu & Iwata, "Index characterization of differential-algebraic equations in hybrid analysis for circuit simulation," *Int. J. Circuit Theory and Applications* 38(4):419–440, 2010. Technical report: https://www.keisu.t.u-tokyo.ac.jp/data/2008/METR08-10.pdf
- ✔ Iwata, Takamatsu & Tischendorf, *Mathematics of Computation* 81(278):923–939, 2012. († Title recalled as "Tractability index of hybrid equations for circuit simulation".)
- ✔ Shashkov, Cortes Garcia & Egger, "MONA: A magnetic oriented nodal analysis for electric circuits," *Int. J. Circuit Theory and Applications* 50(9):2997–3012, 2022. https://arxiv.org/abs/2108.05143

**Equation-based (acausal) modelling**
- † Pantelides, "The consistent initialization of differential-algebraic systems," *SIAM J. Scientific and Statistical Computing* 9(2):213–231, 1988.
- † Mattsson & Söderlind, "Index reduction in differential-algebraic equations using dummy derivatives," *SIAM J. Scientific Computing* 14(3):677–692, 1993.
- † Tarjan, "Depth-first search and linear graph algorithms," *SIAM J. Computing* 1(2):146–160, 1972.
- ✔ Cadnip.jl (MNA successor to CedarSim). https://github.com/NyanCAD/Cadnip.jl

**State-space, K-method, DK**
- † Borin, De Poli & Rocchesso, "Elimination of delay-free loops in discrete-time models of nonlinear acoustic systems," *IEEE Trans. Speech and Audio Processing* 8(5):597–605, 2000.
- † Yeh, Abel & Smith, "Automated physical modeling of nonlinear audio circuits for real-time audio effects, Part I: theoretical development," *IEEE Trans. Audio, Speech, and Language Processing* 18(4):728–737, 2010. (A preprint header shows issue 3; check.) https://ccrma.stanford.edu/~dtyeh/papers/yeh10_taslp.pdf
- ✔ Holters & Zölzer, "A generalized method for the derivation of non-linear state-space models from circuit schematics," *Proc. 23rd EUSIPCO*, 2015, pp. 1078–1082. ACME.jl: https://github.com/HSU-ANT/ACME.jl

**Wave digital filters**
- † Fettweis, "Wave digital filters: theory and practice," *Proc. IEEE* 74(2):270–327, 1986.
- ✔ Werner, Smith & Abel, "Wave digital filter adaptors for arbitrary topologies and multiport linear elements," *Proc. DAFx-15*, 2015. https://dafx.de/paper-archive/2015/DAFx-15_submission_53.pdf
- ✔ Werner, Nangia, Smith & Abel, "Resolving wave digital filters with multiple/multiport nonlinearities," *Proc. DAFx-15*, 2015.
- ✔ Bernardini, Bozzo, Fontana & Sarti, "A wave digital Newton–Raphson method for virtual analog modeling of audio circuits with multiple one-port nonlinearities," *IEEE/ACM Trans. Audio, Speech, and Language Processing* 29:2162–2173, 2021.
- ✔ Bernardini et al., "Wave digital extended fixed-point solvers for circuits with multiple one-port nonlinearities," *IEEE Trans. Circuits and Systems I* 72(5):2314–2326, 2025.
- ✔ Chowdhury, "chowdsp_wdf: an advanced C++ library for wave digital circuit modelling," arXiv:2210.12554, 2022.

**Port-Hamiltonian**
- † van der Schaft & Jeltsema, "Port-Hamiltonian systems theory: an introductory overview," *Foundations and Trends in Systems and Control* 1(2–3):173–378, 2014.
- ✔ Falaize & Hélie, "Passive guaranteed simulation of analog audio circuits: a port-Hamiltonian approach," *Applied Sciences* 6(10):273, 2016. https://doi.org/10.3390/app6100273

**Complementarity, piecewise-linear, explicit, TLM**
- † Katzenelson, "An algorithm for solving nonlinear resistor networks," *Bell System Technical J.* 44(8):1605–1620, 1965.
- † Schutt-Ainé, "Latency insertion method (LIM) for the fast transient simulation of large networks," *IEEE Trans. Circuits and Systems I* 48(1):81–89, 2001.
- † Johns & Beurle, "Numerical solution of 2-dimensional scattering problems using a transmission-line matrix," *Proc. IEE* 118(9):1203–1208, 1971.
- † Hui & Christopoulos, "Numerical simulation of power circuits using transmission-line modelling," *IEE Proc. A* 137(6):379–384, 1990.

**Compiled models and simulators**
- † Kuthe, Müller & Schröter, "VerilogAE: an open source Verilog-A compiler for compact model parameter extraction," *IEEE J. Electron Devices Society* 8:1416–1423, 2020.
- ✔ Bűrmen, VACASK presentations. https://fides.fe.uni-lj.si/~arpadb/MIDEM2025/midem2025.pdf and https://www.mos-ak.org/silicon_valley_2024/Presentations/T3_Burmen_MOS-AK_2024.pdf
- ✔ VACASK repository. https://codeberg.org/arpadbuermen/VACASK

## Analyses

**DC**
- † Melville, Trajković, Fang & Watson, "Artificial parameter homotopy methods for the DC operating point problem," *IEEE Trans. CAD* 12(6):861–877, 1993.
- ✔ ngspice ANALYSES file (fallback sequence; status of PSS and pole-zero). https://github.com/imr/ngspice/blob/master/ANALYSES

**Transient**
- † Gear, "Simultaneous numerical solution of differential-algebraic equations," *IEEE Trans. Circuit Theory* 18(1):89–95, 1971.
- † Brayton, Gustavson & Hachtel, "A new efficient algorithm for solving differential-algebraic systems using implicit backward differentiation formulas," *Proc. IEEE* 60(1):98–108, 1972.
- ✔ Bank, Coughran, Fichtner, Grosse, Rose & Smith, "Transient simulation of silicon devices and circuits," *IEEE Trans. CAD* 4(4):436–451, 1985.

**Small-signal: noise, sensitivity, loop gain, distortion**
- † Director & Rohrer, "The generalized adjoint network and network sensitivities," *IEEE Trans. Circuit Theory* 16(3):318–323, 1969.
- † Rohrer, Nagel, Meyer & Weber, "Computationally efficient electronic-circuit noise calculations," *IEEE J. Solid-State Circuits* 6(4):204–213, 1971.
- † Hocevar, Yang, Trick & Epler, "Transient sensitivity computation for MOSFET circuits," *IEEE Trans. CAD* 4(4):609–620, 1985.
- † Middlebrook, "Measurement of loop gain in feedback systems," *Int. J. Electronics* 38(4):485–512, 1975.
- ✔ Tian, Visvanathan, Hantgan & Kundert, "Striving for small-signal stability," *IEEE Circuits and Devices Magazine* 17(1):31–41, 2001. Summary of the $T = (Y_{12}+Y_{21})/(Y_{11}+Y_{22})$ form: https://sites.google.com/site/frankwiedmann/loopgain
- ✔ Roychowdhury, "SPICE3 distortion analysis," M.S. thesis, Memorandum UCB/ERL M89/48, 1989.
- ✔ Li & Pileggi, "Efficient per-nonlinearity distortion analysis for analog and RF circuits," *IEEE Trans. CAD* 22(10):1297–1309, 2003.
- ✔ ngspice manual. https://ngspice.sourceforge.io/docs/ngspice-manual.pdf
- ✔ Qucs technical papers (noise correlation matrices, S-parameter noise). https://qucs.sourceforge.net/docs/technical/technical.pdf

**Periodic steady state, periodic small-signal, oscillators**
- † Nakhla & Vlach, "A piecewise harmonic balance technique for determination of periodic response of nonlinear systems," *IEEE Trans. Circuits and Systems* 23(2):85–91, 1976.
- † Aprille & Trick, "Steady-state analysis of nonlinear circuits with periodic inputs," *Proc. IEEE* 60(1):108–114, 1972.
- ✔ Telichevesky, Kundert & White, "Efficient steady-state analysis based on matrix-free Krylov-subspace methods," *Proc. 32nd DAC*, 1995, pp. 480–484. https://kenkundert.com/docs/dac95.pdf
- ✔ Telichevesky, Kundert & White, "Efficient AC and noise analysis of two-tone RF circuits," *Proc. 33rd DAC*, 1996.
- † Kundert, "Introduction to RF simulation and its application," *IEEE J. Solid-State Circuits* 34(9):1298–1319, 1999. https://designers-guide.org/analysis/rf-sim.pdf
- ✔ Demir, Mehrotra & Roychowdhury, "Phase noise in oscillators: a unifying theory and numerical methods for characterization," *IEEE Trans. Circuits and Systems I* 47(5):655–674, 2000.
- † Hajimiri & Lee, "A general theory of phase noise in electrical oscillators," *IEEE J. Solid-State Circuits* 33(2):179–194, 1998.
- ✔ Djurhuus & Krozer, "A novel phase-noise module for the QUCS circuit simulator," Part I arXiv:2512.10373 (2025), Part II arXiv:2603.07828 (2026). Preprints.

**Multi-time and envelope**
- ✔ Roychowdhury, "Analyzing circuits with widely separated time scales using numerical PDE methods," *IEEE Trans. Circuits and Systems I* 48(5):578–594, 2001.
- ✔ Ngoya & Larchevèque, "Envelope transient analysis: a new method for the transient and steady state analysis of microwave communication circuits and systems," *IEEE MTT-S Int. Microwave Symp.*, 1996, pp. 1365–1368.
- ✔ Narayan & Roychowdhury, "Analyzing oscillators using multitime PDEs," *IEEE Trans. Circuits and Systems I* 50(7):894 ff., 2003. https://jaijeet.github.io/research/PDFs/2003-TCAS1-Narayan-Roychowdhury.pdf

**Relaxation and event-driven**
- † Lelarasmee, Ruehli & Sangiovanni-Vincentelli, "The waveform relaxation method for time-domain analysis of large scale integrated circuits," *IEEE Trans. CAD* 1(3):131–145, 1982.
- † Newton & Sangiovanni-Vincentelli, "Relaxation-based electrical simulation," *IEEE Trans. CAD* 3(4):308–331, 1984.
- † Rabbat, Sangiovanni-Vincentelli & Hsieh, "A multilevel Newton algorithm with macromodeling and latency for the analysis of large-scale nonlinear circuits in the time domain," *IEEE Trans. Circuits and Systems* 26(9):733–741, 1979.
- ✔ Davis, "An overview of algorithms in Gnucap," *Proc. 15th Biennial University/Government/Industry Microelectronics Symposium*, 2003. Gnucap manual: https://www.gnu.org/software/gnucap/gnucap-man.pdf

**Exponential integrators and model-order reduction**
- ✔ Zhuang, Yu, Kang, Wang & Cheng, "An algorithmic framework for efficient large-scale circuit simulation using exponential integrators," *Proc. DAC*, 2015. https://arxiv.org/abs/1511.04515
- † Weng, Chen & Cheng, "Time-domain analysis of large-scale circuits by matrix exponential method with adaptive control," *IEEE Trans. CAD* 31(8):1180–1193, 2012.
- † Pillage & Rohrer, "Asymptotic waveform evaluation for timing analysis," *IEEE Trans. CAD* 9(4):352–366, 1990.
- † Feldmann & Freund, "Efficient linear circuit analysis by Padé approximation via the Lanczos process," *IEEE Trans. CAD* 14(5):639–649, 1995.
- † Odabasioglu, Celik & Pileggi, "PRIMA: passive reduced-order interconnect macromodeling algorithm," *IEEE Trans. CAD* 17(8):645–654, 1998.
- † Rewieński & White, "A trajectory piecewise-linear approach to model order reduction and fast simulation of nonlinear circuits and micromachined devices," *IEEE Trans. CAD* 22(2):155–170, 2003.
- † Gustavsen & Semlyen, "Rational approximation of frequency domain responses by vector fitting," *IEEE Trans. Power Delivery* 14(3):1052–1061, 1999.

**Statistical**
- † Pelgrom, Duinmaijer & Welbers, "Matching properties of MOS transistors," *IEEE J. Solid-State Circuits* 24(5):1433–1440, 1989.
- ✔ Zhang, El-Moselhy, Elfadel & Daniel, "Stochastic testing method for transistor-level uncertainty quantification based on generalized polynomial chaos," *IEEE Trans. CAD* 32(10):1533–1545, 2013. https://arxiv.org/abs/1409.4831
- ✔ Zhang et al., "Efficient uncertainty quantification for the periodic steady state of forced and autonomous circuits," *IEEE Trans. Circuits and Systems II*, 2013. https://arxiv.org/abs/1409.4826

## Linear solvers and GPU

- ✔ Davis & Palamadai Natarajan, "Algorithm 907: KLU, a direct sparse solver for circuit simulation problems," *ACM Trans. Mathematical Software* 37(3), Article 36, 2010. https://dl.acm.org/doi/10.1145/1824801.1824814
- † Kundert, "Sparse matrix techniques," in *Circuit Analysis, Simulation and Design*, North-Holland, 1986 (Sparse 1.3).
- ✔ Booth, Rajamanickam & Thornquist, "Basker: a threaded sparse LU factorization utilizing hierarchical parallelism and data layouts," arXiv:1601.05725, 2016.
- ✔ Chen, Wang & Yang, "A fast parallel sparse solver for SPICE-based circuit simulators," *Proc. DATE*, 2015. https://nicsefc.ee.tsinghua.edu.cn//nics_file/pdf/publications/2015/DATE15_23.pdf
- ✔ Chen, "CKTSO: high-performance parallel sparse linear solver for general circuit simulations," arXiv:2411.14082, 2024.
- ✔ Peng & Tan, "GLU3.0: fast GPU-based parallel sparse LU factorization for circuit simulation," *IEEE Design & Test*, 2020. https://arxiv.org/abs/1908.00204
- ✔ Chen, Ren, Wang & Yang, "GPU-accelerated sparse LU factorization for circuit simulation with performance modeling," *IEEE Trans. Parallel and Distributed Systems*. († Volume 26(3), 2015, recalled.)
- ✔ Gulati, Croix, Khatri & Shastry, "Fast circuit simulation on graphics processing units," *Proc. ASP-DAC*, 2009. https://www.aspdac.com/aspdac2009/archive/pdf/4C-6s.pdf
- ✔ "A parallel harmonic balance method based on GPU for efficient periodic steady-state analysis," IEEE conference paper. https://ieeexplore.ieee.org/document/10832069/
- ✔ Han, *Scalable integrated circuit simulation algorithms for energy-efficient teraflop heterogeneous parallel computing platforms*, PhD dissertation, Michigan Technological University (TinySPICE; GPU harmonic balance). https://digitalcommons.mtu.edu/etdr/86/
- ✔ GAPAS: GPU-accelerated periodic Arnoldi shooting solver for periodic steady-state analysis. https://dr.ntu.edu.sg/server/api/core/bitstreams/f820b934-6bb3-4c02-81f5-8a2fc8990936/content

## Open-source simulators referred to

| Tool | What to look at | Link |
|---|---|---|
| ngspice | classic MNA stamps; `.op .dc .tf .ac .pz .noise .sens .disto .sp .tran`; experimental `pss` | https://ngspice.sourceforge.io |
| Xyce | f/q DAE, HB, MPDE, adjoint sensitivities, sampling and PCE | https://xyce.sandia.gov |
| VACASK + OpenVAF-reloaded | OSDI models, multitone HB, stability analysis | https://codeberg.org/arpadbuermen/VACASK |
| Gnucap | event queue, incremental matrix update | https://www.gnu.org/software/gnucap/ |
| Qucsator / Qucs-S | S-parameters with noise, HB | https://qucs.sourceforge.net |
| Cadnip.jl | compiled, differentiable MNA in Julia | https://github.com/NyanCAD/Cadnip.jl |
| OpenModelica, ModelingToolkit.jl | acausal modelling | — |
| ACME.jl | generalised state-space method | https://github.com/HSU-ANT/ACME.jl |
| chowdsp_wdf, RT-WDF, pywdf | wave digital filters | https://github.com/Chowdhury-DSP/chowdsp_wdf |
| PyPHS | port-Hamiltonian | — |
| SICONOS | complementarity / nonsmooth | — |
| Lcapy, SLiCAP | symbolic analysis | — |
