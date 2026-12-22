// idea: r3-MGRIT
// name: Multigrid in time (two levels, full approximation; also PFASST's structure, r5t-C4)
// changes: ngspice's own grid is solved by cycles: every coarse interval of `coarsen` steps is integrated at once (relaxation
//          F, or F-C-F with relax=2), then a coarse solve with steps `coarsen` times as long corrects the interval ends
// class: approximate (another iteration on the same equations)
// bench: tran
// hooks: transient
// term: rounds
// options: coarsen=4 cycles=2 relax=2 implicit=1 (order of the coarse integrator)
// kill: at the fewest cycles that bring the error within 1.1 of ngspice's, a cycle's rounds on 16 cores, with every level
//       below the first for nothing, times the cycles, leave less than the window's 4x on the busy group
// kill-if: least_saving("busy", "rounds") < 4 or error_ratio("busy") > 1.1
// record: none; nothing on a transistor circuit was found in print (round 3, literature)
#include "stepper.hpp"

IDEA(multigrid_in_time, "r3-MGRIT") {
    const int m = run.option("coarsen", 4), cycles = run.option("cycles", 2), relax = run.option("relax", 2), order = run.option("implicit", 1), cores = 16;
    run.hooks.transient.replace(idea, [=](Run& run) {
        const Vec start = run.history.front().x;
        auto own = run.hooks.transient.call;
        run.hooks.transient.call = nullptr;                     // ngspice's run gives the grid
        run_transient(run, start);
        run.hooks.transient.call = own;
        const std::vector<Point> known = run.published;
        const int steps = known.size();
        run.published.clear();
        run.count = {};
        Vec time{0};
        for (const Point& p : known) time.push_back(p.time);
        Ints first_order(steps + 1, 0);
        for (int k = 0; k < steps; k++)
            for (double b : run.breakpoints) if (std::fabs(time[k] - b) <= run.breakpoint_gap) first_order[k + 1] = 1;
        const int intervals = (steps + m - 1) / m;
        Stepper stepper(run);
        long longest = 0;                                       // the longest interval of a parallel phase, in rounds
        bool failed = false;
        auto fine = [&](Vec x, int interval, std::vector<Vec>* keep) {
            long rounds = 0;
            for (int k = interval * m; k < std::min(steps, (interval + 1) * m); k++) {
                const int r = stepper.step(x, time[k], time[k + 1] - time[k], first_order[k + 1] ? 1 : 2);
                if (!r) failed = true;
                rounds += r ? r : 40;
                if (keep) (*keep)[k + 1] = x;
            }
            longest = std::max(longest, rounds);
            return x;
        };
        long coarse_rounds = 0;
        auto coarse = [&](Vec x, int interval) {
            const double a = time[interval * m], b = time[std::min(steps, (interval + 1) * m)];
            const int r = stepper.step(x, a, b - a, order);
            if (!r) failed = true;
            coarse_rounds += r ? r : 40;
            return x;
        };
        std::vector<Vec> at(intervals + 1), guess(intervals + 1), path(steps + 1);
        at[0] = start;
        for (int i = 0; i < intervals; i++) { guess[i + 1] = coarse(at[i], i); at[i + 1] = guess[i + 1]; }
        const long opening = coarse_rounds;
        double critical = 0;                                    // rounds one after another on `cores` cores
        for (int cycle = 0; cycle < cycles; cycle++) {
            for (int sweep = 1; sweep < relax; sweep++) {       // F then C, without a correction
                longest = 0;
                std::vector<Vec> next = at;
                for (int i = 0; i < intervals; i++) next[i + 1] = fine(at[i], i, nullptr);
                at = next;
                critical += longest * std::ceil(double(intervals) / cores);
                for (int i = 0; i < intervals; i++) guess[i + 1] = coarse(at[i], i);
            }
            longest = 0;
            std::vector<Vec> ends(intervals + 1);
            for (int i = 0; i < intervals; i++) ends[i + 1] = fine(at[i], i, &path);
            critical += longest * std::ceil(double(intervals) / cores);
            for (int i = 0; i < intervals; i++) {
                const Vec again = coarse(at[i], i);
                for (size_t n = 0; n < at[i + 1].size(); n++) at[i + 1][n] = ends[i + 1][n] + (again[n] - guess[i + 1][n]);
                guess[i + 1] = again;
            }
        }
        // The published run: every interval once more from the corrected ends (the F-relaxation that closes a cycle).
        longest = 0;
        for (int i = 0; i < intervals; i++) fine(at[i], i, &path);
        critical += longest * std::ceil(double(intervals) / cores);
        run.count.rounds = critical;
        run.count.steps = steps;
        run.count.notes["coarse_rounds_a_pass"] = opening;
        run.count.notes["failed"] = failed;
        for (int k = 1; k <= steps; k++) { Point p; p.time = time[k]; p.h = time[k] - time[k - 1]; p.x = path[k]; run.published.push_back(std::move(p)); }
    });
}
