// idea: RS-Grow
// name: Let the step grow four times (with src-growth, the same idea)
// changes: after an accepted step the next may be `growth` times as long, not twice
// class: approximate (another grid)
// bench: tran
// hooks: judge
// term: steps
// options: growth=4
// kill: under 1.1x fewer steps at equal error on the circuits without a transistor
// kill-if: at_equal_error("free", "steps") < 1.1
// record: none; RSpice does it on linear circuits
#include "../engine/run.hpp"
#include <algorithm>

IDEA(growth, "RS-Grow") {
    const double g = run.option("growth", 4);
    run.hooks.judge.replace(idea, [=](Run&, Clock& c, const Step& step, const Bound& bound) {
        const double h = step.h;
        if (c.first) { c.first = false; c.time += h; return true; }
        double next = std::min(g * h, bound.at(c.order));
        c.limit = Limit::error;
        if (next <= .9 * h) { c.next_step = next; return false; }
        if (c.order == 1) { next = std::min(g * h, bound.second); c.order = next <= 1.05 * h ? 1 : 2; }
        if (next == g * h) c.limit = Limit::growth;
        c.time += h;
        c.next_step = next;
        return true;
    });
}
