// idea: cp-bits
// name: Device outputs rounded to fewer bits: the bit census
// changes: after an evaluation every current, charge, conductance and capacitance is rounded to a number of bits, as if a
//          narrower kernel had made it. `early`: only in iterates that will not be the last, told by the last update
// class: no worse
// bench: tran
// hooks: evaluate (wraps)
// term: iterations
// options: slopes=53, values=53: bits kept of a mantissa (f32 keeps 24; what an f32 kernel delivers after its own rounding is
//          taken as 18). early=0: 1 rounds both only in a step's first evaluation and where the step's last update was over
//          `far` tolerances (ngspice accepts under 1), and leaves the other evaluations whole. far=10
// kill: with ce-publish, alone and in r5w-W at width 8 and 32 (strict=1); the limit is CAMPAIGN.md's, on every fast case.
//       ES-H1, ES-G4, ES-H2 (slopes=24, 18): the slopes may be narrow if iterations stay within 1% and the added error
//       inside its limit; at 18 bits if 24 passes and an f32 kernel is to be used as it stands.
//       R5-F32, r5-eval-f32 (early=1 slopes=18 values=18): dead if iterations or rounds rise by over 5% on the busy group, or
//       under half of the evaluations can be narrow in the window, or an added error passes its limit
// kill-if: False
// record: f32 slopes on every iteration lost two decks of 958 and moved points by up to 9e-9 V (ESpice, the point published
//         being the one linearised at)
#include "../engine/run.hpp"
#include <cmath>

IDEA(bits, "cp-bits") {
    const int slopes = run.option("slopes", 53), values = run.option("values", 53);
    const bool early = run.option("early", 0);
    const double far = run.option("far", 10);
    auto keep = [](double v, int bits) { if (bits >= 53 || v == 0 || !std::isfinite(v)) return v; int e; const double m = std::frexp(v, &e); return std::ldexp(std::nearbyint(std::ldexp(m, bits)), e - bits); };
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const bool narrow = !early || lane.iterations == 0 || lane.worst > far;
            const long before = run.count.evaluations;
            inner(run, lane);
            if (!narrow) return;
            run.count.notes["narrow_evaluations"] += run.count.evaluations - before;
            for (DeviceState& d : lane.device) {
                for (double& v : d.model.g) v = keep(v, slopes);
                for (double& v : d.model.c) v = keep(v, slopes);
                for (double& v : d.model.f) v = keep(v, values);
                for (double& v : d.model.q) v = keep(v, values);
            }
        };
    });
}
