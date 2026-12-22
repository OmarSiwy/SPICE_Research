// idea: cp-known
// name: What a window would save if it knew the time grid, or the answer
// changes: the steps ngspice accepts, and the voltages at them, come from a run before this one that is not counted.
//          grid=1: every step is proposed at its accepted length and none is rejected; start=1: a step joins at its solution
// class: a bound, not a method
// bench: tran
// hooks: propose, judge, predict (wraps; name it after r5w-W)
// term: rounds
// options: grid=1, start=0
// kill: read at width 32 with cg-couple by=block stop=1e-3 and ce-publish, on logic_10k, tran_chain_10k, sram_10k, logic_1k,
//       ring_1k, sampler_1k. grid=1 bounds every idea that tries several step lengths at once (r5t-C1, es-retry): both are
//       dead on a card if rounds and applications together fall by under 5% on every case, or by less than what the tries cost:
//       one more window in the launch, 1.5 ns a transistor and step on an H100 (evaluation and the bytes of a round).
//       start=1 bounds every predictor; it kills none by itself unless it is under 1.15x
// kill-if: False
// record: 0 to 5 rejections a run at width 1
#include "../engine/run.hpp"
#include <cmath>
#include <memory>

IDEA(known, "cp-known") {
    auto grid = std::make_shared<std::vector<Point>>();
    const bool steps = run.option("grid", 1), start = run.option("start", 0);
    auto make = [=](Run& run) {
        if (!grid->empty()) return;
        Run before;
        before.circuit = run.circuit;
        ngspice_hooks(before);
        before.options = {{"longest_step_scale", run.options.count("longest_step_scale") ? run.options.at("longest_step_scale") : "1"}};
        before.prepare();
        run_transient(before, run.history.front().x);
        *grid = std::move(before.published);
    };
    auto after = [=](double time) { size_t i = 0; while (i + 1 < grid->size() && (*grid)[i].time <= time * (1 + 1e-12) + 1e-20) i++; return i; };
    if (steps) {
        run.hooks.propose.replace(idea, [=](Run& run, Clock& c) {
            make(run);
            const size_t i = after(c.time);
            c.next_step = i + 1 == grid->size() ? std::max((*grid)[i].h, run.end - c.time) : (*grid)[i].time - c.time;
            return Step{c.next_step, (*grid)[i].order, 1, Limit::cap};
        });
        run.hooks.judge.replace(idea, [](Run&, Clock& c, const Step& step, const Bound&) { c.time += step.h; c.first = false; return true; });
    }
    if (start) run.hooks.predict.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) { inner(run, lane, past); make(run); lane.x = (*grid)[after(lane.time * (1 - 1e-9))].x; };
    });
}
