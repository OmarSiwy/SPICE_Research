// idea: r5t-C5
// name: Quadratic prediction
// changes: a step's first iterate is the parabola through three accepted points, not the line through two
// class: tolerance
// bench: tran
// hooks: predict
// term: iterations
// kill: under 1.05x fewer iterations at equal error on the busy group
// kill-if: at_equal_error("busy", "iterations") < 1.05
// record: 589 to 519-526 iterations on tran_chain_100, 476 to 479-483 on tran_post_200 (r5 small, r5 timeloop)
#include "../engine/run.hpp"

IDEA(quadratic, "r5t-C5") {
    run.hooks.predict.replace(idea, [](Run&, Lane& lane, const Past& past) {
        const Point &one = past(1), &two = past(2), &three = past(3);
        lane.device = one.device;
        const double t = lane.time, a = one.time, b = two.time, c = three.time;
        double wa, wb, wc = 0;
        if (b > c) { wa = (t - b) * (t - c) / ((a - b) * (a - c)); wb = (t - a) * (t - c) / ((b - a) * (b - c)); wc = (t - a) * (t - b) / ((c - a) * (c - b)); }
        else { const double slope = lane.h / one.h; wa = 1 + slope; wb = -slope; }
        for (size_t n = 0; n < lane.x.size(); n++) lane.x[n] = wa * one.x[n] + wb * two.x[n] + wc * three.x[n];
    });
}
