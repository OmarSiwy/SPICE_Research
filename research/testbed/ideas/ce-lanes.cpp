// idea: ce-lanes
// name: Replay across the lanes of a window
// changes: ce-budget on a window of steps, where a device may also take the linear model that the same device has in a
//          neighbouring lane. A model is a tangent at a point: whose lane it was made for does not matter, the rule asks only
//          how far that point is. Read are the models as they stood after the round before, so that no lane waits for another
// class: no worse
// bench: tran
// hooks: evaluate
// term: evaluations
// options: look=1: so many lanes on either side are asked, the lane's own model first, then the nearest (0: ce-budget);
//          those of engine/budget.hpp
// kill: on none of logic_10k, sram_10k and digital_pll, at widths 8, 16 and 32 with r5w-W (strict=1), cg-couple and ce-publish,
//       10% fewer evaluations than ce-budget there; or over the accuracy limit on any case of gain, attack, busy, or those three
// line for the window as the form on 16 cores, written before the first count of a replay with cg-couple (22 Dec, 19:26): it takes
//       the plain loop's place where its price at the best width of 8, 16 and 32 is at most 0.8 of the plain loop's on at
//       least two of logic_10k, sram_10k and digital_pll and above it on none, added error inside the limit everywhere.
//       Prices: campaign/combined/window.py, written before the counts too. The plain loop's linear part there is what the
//       two-core measurement says of 16 cores, and beside it the matrix batch's 45 ms on logic_10k; if the two answers
//       differ, both are reported and the window is not taken
// result (campaign/combined/logs/window): as a rule of its own it passes by a hair, 10.3% fewer evaluations than ce-budget on
//       sram_10k at width 32, 3 to 9% elsewhere, and its two more tests a device cost as much as that saves: not worth having.
//       The window: line NOT met. Best price over the plain loop's, by the committed units: logic_10k 0.87 to 1.04, sram_10k 1.04 to
//       1.23, digital_pll 0.70 to 0.87, by which end of the plain loop's linear part one takes (logs/window/price.txt). With the units
//       of the program since made faster the most favourable end reads 0.75, 0.97, 0.68, which would pass: near, not decided by counts
#include "../engine/budget.hpp"
#include <map>
#include <memory>

IDEA(lanes, "ce-lanes") {
    struct Kept { std::vector<Linear> model; std::vector<Curve> curve; };
    auto curves = std::make_shared<std::map<long, std::vector<Curve>>>();   // by lane
    auto before_round = std::make_shared<std::vector<Kept>>();              // every lane as it was when the round began
    auto newest = std::make_shared<long>(-1);
    const int look = run.option("look", 1);
    run.hooks.evaluate.replace(idea, [=](Run& run, Lane& lane) {
        const size_t count = lane.device.size();
        ReplayBudget rule = ReplayBudget::of(run);
        rule.length = lane.formula.a > 0 ? run.end : 0;
        const bool in_window = !run.window.empty() && &lane >= &run.window.front() && &lane <= &run.window.back();
        const int at = in_window ? int(&lane - &run.window.front()) : 0, width = in_window ? run.window.size() : 1;
        auto of = [&](Lane& l) -> std::vector<Curve>& {
            if (!curves->count(l.id)) {                         // a new lane knows what the one before it knew
                const auto known = curves->find(*newest);
                (*curves)[l.id] = known == curves->end() ? std::vector<Curve>(count) : std::vector<Curve>(known->second);
                while (curves->begin()->first < l.id - 200) curves->erase(curves->begin());
            }
            *newest = std::max(*newest, l.id);
            return (*curves)[l.id];
        };
        if (at == 0) {
            before_round->assign(look > 0 && width > 1 ? width : 0, {});
            for (size_t k = 0; k < before_round->size(); k++) {
                Kept& kept = (*before_round)[k];
                kept.curve = of(run.window[k]);
                kept.model.resize(count);
                for (size_t i = 0; i < count; i++) kept.model[i] = run.window[k].device[i].model;
            }
        }
        std::vector<Curve>& curve = of(lane);
        Ints awake;
        std::vector<std::array<double, 4>> points;
        long asked = 0, taken = 0;
        for (size_t i = 0; i < count; i++) {
            std::array<double, 4> point;
            const bool limited = run.device_point(lane, i, point);
            DeviceState& device = lane.device[i];
            bool quiet = false;
            if (!limited && !lane.full_next) {
                asked++;
                quiet = rule.replays(curve[i], point.data(), device.model.at);
                if (!before_round->empty()) for (int away = 1; away <= look && !quiet; away++) for (int k : {at - away, at + away}) {
                    if (k < 0 || k >= width || quiet) continue;
                    const Kept& other = (*before_round)[k];
                    asked++;
                    if (!rule.replays(other.curve[i], point.data(), other.model[i].at)) continue;
                    device.model = other.model[i];
                    curve[i] = other.curve[i];
                    quiet = true;
                    taken++;
                }
            }
            if (quiet) { std::copy(point.begin(), point.end(), device.point); continue; }
            awake.push_back(i);
            points.push_back(point);
        }
        std::vector<Linear> before(awake.size());
        for (size_t j = 0; j < awake.size(); j++) before[j] = lane.device[awake[j]].model;
        run.evaluate_devices(lane, awake, points);
        for (size_t j = 0; j < awake.size(); j++) rule.learn(curve[awake[j]], lane.device[awake[j]].model, before[j], !lane.values_only);
        run.count.tests += asked;
        lane.tested_devices += asked;
        run.count.bytes += 96. * asked;
        run.count.notes["taken_from_a_lane"] += taken;
    });
}
