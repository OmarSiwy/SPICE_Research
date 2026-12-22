// What finding the devices to evaluate costs, on the iterates of a real run (cA11-latency's `trace`): a test of every
// device, as r5t-R1 does, against one comparison a node and a visit to the devices of the nodes that left their range.
//   wake_time <case.txt> <trace> <trust 0|1> [repeats]
// Both sides keep their own references, and both must find every device the trace evaluated; it says so if one misses. The visits a
// round must be those the idea counted (`visited` over its rounds): the first version of this file gave devices that the trace
// never evaluates no reference, visited them all in every round, and its times were void.
// One core. Times count only under the machine's lock.
#include "../../testbed/engine/circuit.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <immintrin.h>

Card make_card(const std::string&) { return {nullptr, 1, 0}; }       // the deck alone: no model is evaluated here

static double now() { return std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

struct Round { const double* x; const int* awake; const double* radius; int count; };

int main(int argc, char** argv) {
    if (argc < 4) return 2;
    const Circuit c = Circuit::read(argv[1]);
    const bool trust = std::atoi(argv[3]);
    const int repeats = argc > 4 ? std::atoi(argv[4]) : 3, N = c.nodes, D = c.devices.size();
    std::vector<Vec> xs;
    std::vector<Ints> lists;
    std::vector<Vec> radii;
    FILE* f = std::fopen(argv[2], "rb");
    for (;;) {
        Vec x(N);
        if (std::fread(x.data(), 8, N, f) != (size_t)N) break;
        int n;
        if (std::fread(&n, 4, 1, f) != 1) break;
        Ints list(n);
        Vec r(n);
        for (int j = 0; j < n; j++) if (std::fread(&list[j], 4, 1, f) != 1 || std::fread(&r[j], 8, 1, f) != 1) return 1;
        xs.push_back(std::move(x)); lists.push_back(std::move(list)); radii.push_back(std::move(r));
    }
    std::fclose(f);

    std::vector<Ints> node(4, Ints(D));
    for (int i = 0; i < D; i++) for (int k = 0; k < 4; k++) node[k][i] = c.devices[i].node[k];
    std::vector<char> fixed(N, 0);
    fixed[0] = 1;
    for (const Source& s : c.sources) if (s.is_dc) fixed[s.node] = 1;
    Ints start(N + 1, 0), at_node;
    for (int n = 0; n < N; n++) { if (!fixed[n]) for (int i : c.devices_at[n]) at_node.push_back(i); start[n + 1] = at_node.size(); }
    const double kink = trust ? 1e-4 : 0;

    // Every device starts with a model at the start of the run; the first iterate stands for it, a step of 0.01 ps away.
    std::vector<Vec> first(4, Vec(D));
    for (int k = 0; k < 4; k++) for (int i = 0; i < D; i++) first[k][i] = xs[0][node[k][i]];

    double best_all = 1e300, best_node = 1e300, best_replay = 1e300;
    long compared = 0, visited = 0, rebuilt = 0, evaluated = 0, missed_all = 0, missed_node = 0;
    for (int repeat = 0; repeat < repeats; repeat++) {
        // ---- every device ----
        std::vector<Vec> ref = first;
        Vec radius(D, 1e-6);
        Vec g(16 * D, 1e-5), out(4 * D), value(4 * D, 1e-6);     // a linear model to replay: 8 rows of 4 in the real one
        Ints found(D + 8);
        double t_all = 0, t_replay = 0;
        missed_all = 0;
        for (size_t round = 0; round < xs.size(); round++) {
            const double* x = xs[round].data();
            const double t0 = now();
            int n = 0, i = 0;
            const __m512d magnitude = _mm512_castsi512_pd(_mm512_set1_epi64(0x7fffffffffffffff)), zero = _mm512_setzero_pd(), k0 = _mm512_set1_pd(kink);
            __m256i lane = _mm256_setr_epi32(0, 1, 2, 3, 4, 5, 6, 7);
            for (; i + 8 <= D; i += 8, lane = _mm256_add_epi32(lane, _mm256_set1_epi32(8))) {
                __m512d v[4], m[4];
                for (int k = 0; k < 4; k++) { v[k] = _mm512_i32gather_pd(_mm256_loadu_si256((const __m256i*)&node[k][i]), x, 8); m[k] = _mm512_sub_pd(v[k], _mm512_loadu_pd(&ref[k][i])); }
                __m512d move = zero;
                if (trust) for (int k : {0, 1, 3}) move = _mm512_max_pd(move, _mm512_and_pd(magnitude, _mm512_sub_pd(m[k], m[2])));
                else for (int k = 0; k < 4; k++) move = _mm512_max_pd(move, _mm512_and_pd(magnitude, m[k]));
                const __m512d vds = _mm512_sub_pd(v[0], v[2]), was = _mm512_sub_pd(_mm512_loadu_pd(&ref[0][i]), _mm512_loadu_pd(&ref[2][i]));
                const __mmask8 crossed = (_mm512_cmp_pd_mask(vds, zero, _CMP_GE_OQ) ^ _mm512_cmp_pd_mask(was, zero, _CMP_GE_OQ)) & _mm512_cmp_pd_mask(_mm512_and_pd(magnitude, vds), k0, _CMP_GT_OQ);
                const __mmask8 awake = crossed | _mm512_cmp_pd_mask(move, _mm512_loadu_pd(&radius[i]), _CMP_GT_OQ);
                _mm256_mask_compressstoreu_epi32(&found[n], awake, lane);
                n += __builtin_popcount(awake);
            }
            for (; i < D; i++) {
                double move = 0, d[4];
                for (int k = 0; k < 4; k++) d[k] = x[node[k][i]] - ref[k][i];
                for (int k = 0; k < 4; k++) move = std::max(move, std::fabs(trust ? d[k] - d[2] : d[k]));
                const double vds = x[node[0][i]] - x[node[2][i]];
                if (move > radius[i] || ((vds >= 0) != (ref[0][i] >= ref[2][i]) && std::fabs(vds) > kink)) found[n++] = i;
            }
            const double t1 = now();
            // The replay of the quiet ones: current and charge from the slopes, as the residual form needs them.
            for (int pass = 0; pass < 2; pass++)
                for (int j = 0; j < D; j++) {
                    double d[4];
                    for (int k = 0; k < 4; k++) d[k] = x[node[k][j]] - ref[k][j];
                    for (int r = 0; r < 4; r++) { double s = value[4 * j + r]; for (int k = 0; k < 4; k++) s += g[16 * j + 4 * r + k] * d[k]; out[4 * j + r] = s; }
                }
            const double t2 = now();
            for (size_t j = 0; j < lists[round].size(); j++) {
                const int device = lists[round][j];
                if (!std::binary_search(found.begin(), found.begin() + n, device)) missed_all++;
                for (int k = 0; k < 4; k++) ref[k][device] = x[node[k][device]];
                radius[device] = radii[round][j];
            }
            t_all += t1 - t0;
            t_replay += t2 - t1;
        }
        best_all = std::min(best_all, t_all);
        best_replay = std::min(best_replay, t_replay);

        // ---- nodes first ----
        ref = first;
        std::fill(radius.begin(), radius.end(), 1e-6);
        Vec low(N, 1e18), high(N, -1e18);           // no ranges yet: every node has left
        for (int n = 0; n < N; n++) if (fixed[n]) low[n] = -1e18, high[n] = 1e18;
        Ints left(N + 8), seen(D, -1);
        double t_node = 0;
        compared = visited = rebuilt = evaluated = missed_node = 0;
        auto tighten = [&](int i, int only) {
            const int nd[4] = {node[0][i], node[1][i], node[2][i], node[3][i]};
            const double r = radius[i] * (fixed[nd[2]] || !trust ? 1 : .5);
            for (int k = 0; k < 4; k++) if (only < 0 || nd[k] == only) { low[nd[k]] = std::max(low[nd[k]], ref[k][i] - r); high[nd[k]] = std::min(high[nd[k]], ref[k][i] + r); }
            if ((only >= 0 && nd[0] != only && nd[2] != only) || nd[0] == nd[2]) return;
            const bool forward = ref[0][i] >= ref[2][i];
            if (fixed[nd[2]]) { if (forward) low[nd[0]] = std::max(low[nd[0]], ref[2][i] - kink); else high[nd[0]] = std::min(high[nd[0]], ref[2][i] + kink - 1e-15); }
            else {
                const double middle = .5 * (ref[0][i] + ref[2][i]), half = .5 * kink;
                if (forward) { low[nd[0]] = std::max(low[nd[0]], middle - half); high[nd[2]] = std::min(high[nd[2]], middle + half); }
                else { high[nd[0]] = std::min(high[nd[0]], middle + half - 1e-15); low[nd[2]] = std::max(low[nd[2]], middle - half + 1e-15); }
            }
        };
        for (size_t round = 0; round < xs.size(); round++) {
            const double* x = xs[round].data();
            double t0 = now();
            int out_of_range = 0, n = 0;
            __m256i lane = _mm256_setr_epi32(0, 1, 2, 3, 4, 5, 6, 7);
            for (; n + 8 <= N; n += 8, lane = _mm256_add_epi32(lane, _mm256_set1_epi32(8))) {
                const __m512d v = _mm512_loadu_pd(x + n);
                const __mmask8 gone = _mm512_cmp_pd_mask(v, _mm512_loadu_pd(&low[n]), _CMP_LT_OQ) | _mm512_cmp_pd_mask(v, _mm512_loadu_pd(&high[n]), _CMP_GT_OQ);
                _mm256_mask_compressstoreu_epi32(&left[out_of_range], gone, lane);
                out_of_range += __builtin_popcount(gone);
            }
            for (; n < N; n++) if (x[n] < low[n] || x[n] > high[n]) left[out_of_range++] = n;
            int awake = 0;
            for (int l = 0; l < out_of_range; l++)
                for (int p = start[left[l]]; p < start[left[l] + 1]; p++) {
                    const int i = at_node[p];
                    if (seen[i] == (int)round) continue;
                    seen[i] = round;
                    visited++;
                    double move = 0, d[4];
                    for (int k = 0; k < 4; k++) d[k] = x[node[k][i]] - ref[k][i];
                    if (trust) for (int k : {0, 1, 3}) move = std::max(move, std::fabs(d[k] - d[2]));
                    else for (int k = 0; k < 4; k++) move = std::max(move, std::fabs(d[k]));
                    const double vds = x[node[0][i]] - x[node[2][i]];
                    if (move > radius[i] || ((vds >= 0) != (ref[0][i] >= ref[2][i]) && std::fabs(vds) > kink)) found[awake++] = i;
                }
            std::sort(found.begin(), found.begin() + awake);
            const double t1 = now();
            for (size_t j = 0; j < lists[round].size(); j++) {
                const int device = lists[round][j];
                if (!std::binary_search(found.begin(), found.begin() + awake, device)) missed_node++;
                for (int k = 0; k < 4; k++) ref[k][device] = x[node[k][device]];
                radius[device] = radii[round][j];
            }
            const double t2 = now();
            for (int l = 0; l < out_of_range; l++) { low[left[l]] = -1e18; high[left[l]] = 1e18; for (int p = start[left[l]]; p < start[left[l] + 1]; p++) tighten(at_node[p], left[l]); rebuilt += start[left[l] + 1] - start[left[l]]; }
            for (int device : lists[round]) tighten(device, -1);
            t_node += t1 - t0 + now() - t2;
            compared += N;
            evaluated += lists[round].size();
        }
        best_node = std::min(best_node, t_node);
    }
    const double rounds = xs.size();
    std::printf("%s trust %d: %d devices, %d nodes, %.0f rounds, a round: %.1f evaluated, %.0f visited, %.0f rebuilt | every device: test %.2f us (%.2f ns a device), replay %.2f us (%.2f ns) | nodes first: %.2f us | test %.2fx less, test and replay %.2fx | missed %ld, %ld\n",
                argv[1], trust, D, N, rounds, evaluated / rounds, visited / rounds, rebuilt / rounds, best_all / rounds / 1e3, best_all / rounds / D, best_replay / rounds / 1e3, best_replay / rounds / D,
                best_node / rounds / 1e3, best_all / best_node, (best_all + best_replay) / best_node, missed_all, missed_node);
}
