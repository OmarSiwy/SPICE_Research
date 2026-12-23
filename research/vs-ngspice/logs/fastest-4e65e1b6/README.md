Raw output of the jobs `fa` and `fb`, 23 Dec 2026, commit 4e65e1b6: the core by default and with replay pinned
(`bypass=budget published=updated`) against ngspice 45.2, whose OpenMP build has its `-O2` here (the jobs print each
build's flags). `fa-jobs.txt` was taken while its fifth job (`builds=stock,native`) still ran.
The column "Apart at equal points" compares row by row and is wrong where the two step grids differ: `logic_1k_t50` with
replay says 31 mV and is 5.6 mV along the waveform (fastest.py does so since 01feb0c3).
No fine table for the two `_use` decks (their accuracy: tenth.py), and `tran_chain_10k` and `tran_post_2k` have only idle watched nodes.
