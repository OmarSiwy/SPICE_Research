// idea: c-ros3p
// name: c-row with two evaluations a step (ROS3P)
// changes: as c-row; three stages, two of them at one point: one factor, three solves and two evaluations a step
// class: approximate (another integrator)
// bench: tran
// hooks: transient
// term: rounds
// options: those of c-row, but loose=60
// setting: loose=60 cap=1 cut=0.1 growth=2, one for every case, fixed 2026-12-22 after eight small cases and before
//          `gain`, `attack`, everything of 1,000 transistors and more, and the new fine files
// kill: worse than ngspice at every `loose` of 10, 20, 30 on a stiff mesh or on more than one fast case, or not under c-row's
//       rounds (three a step) by 1.2x at the setting that is no worse
// record: c-row takes 0.63 to 0.68x of ngspice's rounds in a row on rings and chains at equal error, for its three
//         evaluations a step (this campaign)
#include "stepper.hpp"

void install_ros3p(Run& run, const std::string& idea);       // c-row.cpp: one program for both methods

IDEA(two_evaluations, "c-ros3p") { install_ros3p(run, idea); }
