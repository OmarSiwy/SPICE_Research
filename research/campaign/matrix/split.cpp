// One direction of the held solve (sweep, product, orthogonalisation) on 1 to N cores, and the sweep with W right sides.
//
//   split <dump of the held and the exact matrix> <cut of L> <threads,threads,...> [order file]
//
// The sweep is cut by the elimination tree: each core owns whole subtrees, writes what they owe the top into a buffer of
// its own, and one core does the top between two barriers. Prints JSON lines; `off` is the answer's distance from
// SparseFactor::solve, relative.
#include "common.hpp"
#include "../../testbed/engine/sparse_factor.hpp"
#include <atomic>
#include <chrono>
#include <cstring>
#include <memory>
#include <pthread.h>
#include <thread>

static double wall() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

struct Barrier {
    int count;
    alignas(64) std::atomic<int> arrived{0};
    alignas(64) std::atomic<int> round{0};
    explicit Barrier(int n) : count(n) {}
    void wait() {
        const int now = round.load(std::memory_order_relaxed);
        if (arrived.fetch_add(1, std::memory_order_acq_rel) + 1 == count) { arrived.store(0, std::memory_order_relaxed); round.store(now + 1, std::memory_order_release); }
        else while (round.load(std::memory_order_acquire) == now) __builtin_ia32_pause();
    }
};

// L renumbered so that each core's steps follow one another, the top last.
struct Split {
    int n = 0, threads = 1;
    Ints from;                          // steps [from[t], from[t + 1]) are core t's, from[threads] .. n the top
    Ints start, row;
    std::vector<float> value, inverse;
    Ints back;                          // new step -> step of the factor it was cut from
    double top_share = 0, worst_share = 0;
};

static Split cut_tree(const SparseFactor& l, int threads) {
    const int n = l.n;
    Ints parent(n, -1);
    std::vector<double> work(n, 1), under(n, 0);
    double all = 0;
    for (int j = 0; j < n; j++) { if (l.start[j] < l.start[j + 1]) parent[j] = l.row[l.start[j]]; work[j] = 2 + l.start[j + 1] - l.start[j]; all += work[j]; }
    for (int j = 0; j < n; j++) { under[j] += work[j]; if (parent[j] >= 0) under[parent[j]] += under[j]; }
    Split best;
    double least = 1e300;
    // Two ways to choose the top, each at several sizes; the shortest chain wins. A negative limit takes the last steps of the
    // order (a dissection puts its separators there, minimum degree its core); a positive one the steps with too much under
    // them. A thinned L hides part of its tree, and then only the first way finds pieces of equal size.
    for (double limit : {-.005, -.01, -.02, -.03, -.05, -.08, -.12, -.18, -.25, 1.0, .7, .5, .35, .25, .17, .12, .08, .05, .03}) {
        std::vector<char> top(n, 0);
        const double most = threads == 1 || limit < 0 ? 1e300 : limit * all / threads;
        for (int j = 0; j < n; j++) {
            if (under[j] > most || (threads > 1 && limit < 0 && j >= n * (1 + limit))) top[j] = 1;
            if (top[j]) for (int p = l.start[j]; p < l.start[j + 1]; p++) top[l.row[p]] = 1;
        }
        Ints piece(n);
        for (int j = 0; j < n; j++) piece[j] = j;
        std::function<int(int)> find = [&](int v) { while (piece[v] != v) v = piece[v] = piece[piece[v]]; return v; };
        for (int j = 0; j < n; j++) if (!top[j]) for (int p = l.start[j]; p < l.start[j + 1]; p++) if (!top[l.row[p]]) piece[find(j)] = find(l.row[p]);
        std::vector<double> weight(n, 0);
        double above = 0;
        for (int j = 0; j < n; j++) (top[j] ? above : weight[find(j)]) += work[j];
        Ints roots;
        for (int j = 0; j < n; j++) if (!top[j] && find(j) == j) roots.push_back(j);
        std::sort(roots.begin(), roots.end(), [&](int a, int b) { return weight[a] > weight[b]; });
        std::vector<double> load(threads, 0);
        Ints owner(n, -1);
        for (int r : roots) { const int t = std::min_element(load.begin(), load.end()) - load.begin(); owner[r] = t; load[t] += weight[r]; }
        const double chain = above + *std::max_element(load.begin(), load.end());
        if (chain >= least) continue;
        least = chain;
        best = {};
        best.n = n; best.threads = threads;
        best.top_share = above / all; best.worst_share = *std::max_element(load.begin(), load.end()) / all;
        Ints place(n);
        int at = 0;
        for (int t = 0; t <= threads; t++) { best.from.push_back(at); for (int j = 0; j < n; j++) if ((top[j] ? threads : owner[find(j)]) == t) place[j] = at++; }
        Ints back(n);
        for (int j = 0; j < n; j++) back[place[j]] = j;
        best.back = back;
        best.start.push_back(0);
        for (int k = 0; k < n; k++) { const int j = back[k]; for (int p = l.start[j]; p < l.start[j + 1]; p++) { best.row.push_back(place[l.row[p]]); best.value.push_back(l.value[p]); } best.start.push_back(best.row.size()); best.inverse.push_back(l.inverse[j]); }
        if (threads == 1) break;
    }
    return best;
}

// The part of a sweep that core `t` does; `owed` is its buffer for the top. W values stand in the place of one.
template <int W> static void sweep(const Split& s, float* w, std::vector<std::vector<float>>& owed, int t, Barrier& barrier) {
    const int first = s.from[s.threads], top = s.n - first;
    float* mine = owed[t].data();
    std::memset(mine, 0, sizeof(float) * top * W);
    auto forward = [&](int from, int to, bool split) {
        for (int j = from; j < to; j++) {
            float* x = w + (size_t)j * W;
            for (int p = s.start[j]; p < s.start[j + 1]; p++) {
                float* y = split && s.row[p] >= first ? mine + (size_t)(s.row[p] - first) * W : w + (size_t)s.row[p] * W;
                const float v = s.value[p];
                for (int k = 0; k < W; k++) y[k] -= v * x[k];
            }
            for (int k = 0; k < W; k++) x[k] *= s.inverse[j];
        }
    };
    auto backward = [&](int from, int to) {
        for (int j = to - 1; j >= from; j--) {
            float x[W];
            for (int k = 0; k < W; k++) x[k] = w[(size_t)j * W + k];
            for (int p = s.start[j]; p < s.start[j + 1]; p++) { const float v = s.value[p]; const float* y = w + (size_t)s.row[p] * W; for (int k = 0; k < W; k++) x[k] -= v * y[k]; }
            for (int k = 0; k < W; k++) w[(size_t)j * W + k] = x[k];
        }
    };
    if (s.threads == 1) { forward(0, s.n, false); backward(0, s.n); return; }
    forward(s.from[t], s.from[t + 1], true);
    barrier.wait();
    if (t == 0) {
        for (auto& o : owed) for (int i = 0; i < top * W; i++) w[(size_t)first * W + i] += o[i];
        forward(first, s.n, false);
        backward(first, s.n);
    }
    barrier.wait();
    backward(s.from[t], s.from[t + 1]);
    barrier.wait();
}

// The thinned inverse in place of the sweeps: Z by rows for the first product, by columns for the second. Cores take equal
// shares of the entries; a barrier stands between the two products and after the second.
struct Products { Ints start[2], other[2]; std::vector<float> value[2]; std::vector<Ints> from; };

static Products products_of(const SparseFactor& l, int threads) {
    Products z;
    z.start[1] = l.inverse_start; z.other[1] = l.inverse_row; z.value[1] = l.inverse_value;
    z.start[0].assign(l.n + 1, 0);
    for (int r : l.inverse_row) z.start[0][r + 1]++;
    for (int r = 0; r < l.n; r++) z.start[0][r + 1] += z.start[0][r];
    z.other[0].resize(l.inverse_row.size());
    z.value[0].resize(l.inverse_row.size());
    Ints next(z.start[0].begin(), z.start[0].end() - 1);
    for (int j = 0; j < l.n; j++) for (int p = l.inverse_start[j]; p < l.inverse_start[j + 1]; p++) { const int q = next[l.inverse_row[p]]++; z.other[0][q] = j; z.value[0][q] = l.inverse_value[p]; }
    for (int side = 0; side < 2; side++) {
        Ints cut;
        for (int t = 0; t <= threads; t++) cut.push_back(std::lower_bound(z.start[side].begin(), z.start[side].end(), (long)z.other[side].size() * t / threads) - z.start[side].begin());
        cut[threads] = l.n;
        z.from.push_back(cut);
    }
    return z;
}

template <int W> static void multiply(const Products& z, const std::vector<float>& inverse, const float* in, float* middle, float* out, int t, Barrier& barrier, bool alone) {
    for (int side = 0; side < 2; side++) {
        const float* x = side ? middle : in;
        float* y = side ? out : middle;
        for (int r = z.from[side][t]; r < z.from[side][t + 1]; r++) {
            float sum[W] = {};
            for (int p = z.start[side][r]; p < z.start[side][r + 1]; p++) { const float v = z.value[side][p]; const float* a = x + (size_t)z.other[side][p] * W; for (int k = 0; k < W; k++) sum[k] += v * a[k]; }
            const float d = side ? 1 : inverse[r];
            for (int k = 0; k < W; k++) y[(size_t)r * W + k] = sum[k] * d;
        }
        if (!alone) barrier.wait();
    }
}

static double dot(const double* a, const double* b, int n) { double t[8] = {}; int i = 0; for (; i + 8 <= n; i += 8) for (int k = 0; k < 8; k++) t[k] += a[i + k] * b[i + k]; for (; i < n; i++) t[0] += a[i] * b[i]; return t[0] + t[1] + t[2] + t[3] + t[4] + t[5] + t[6] + t[7]; }

int main(int argc, char** argv) {
    if (argc < 4) stop("split <dump> <cut> <threads,...> [order file, - for none] [cut of the inverse]");
    const Sequence q = read_sequence(argv[1]);
    const Ints order = order_for(q.rows, argc > 4 && std::string(argv[4]) != "-" ? argv[4] : "");
    SparseFactor l;
    if (!l.factor(q.rows, q.values[0].data(), order, std::atof(argv[2]))) stop("not positive");
    const int n = l.n;
    const SparseFactor plain = l;
    const bool inverted = argc > 5;
    if (inverted) l.invert(std::atof(argv[5]));
    Vec check;
    std::string list = argv[3];
    for (char* word = std::strtok(&list[0], ","); word; word = std::strtok(nullptr, ",")) {
        const int threads = std::atoi(word);
        const Split s = cut_tree(l, threads);
        const Products z = inverted ? products_of(l, threads) : Products();
        std::vector<float> in(n), middle((size_t)n * 8), out(n), in8((size_t)n * 8), out8((size_t)n * 8);
        for (int k = 0; k < n; k++) { in[k] = float(q.right[1][order[k]]); for (int w = 0; w < 8; w++) in8[(size_t)k * 8 + w] = in[k]; }
        std::vector<float> w1(n), w8((size_t)n * 8), w16((size_t)n * 16), start(n);
        for (int i = 0; i < n; i++) start[i] = float(q.right[1][order[s.back[i]]]);
        std::vector<std::vector<float>> owed(threads);
        const int basis = 6;                                    // the mean number of earlier directions
        std::vector<Vec> c(basis, Vec(n, 1.0 / std::sqrt(n)));
        Vec x(n, 1.0), y(n, 0);
        std::vector<std::vector<double>> part(threads, std::vector<double>(64, 0));
        Barrier barrier(threads);
        double least[7] = {1e9, 1e9, 1e9, 1e9, 1e9, 1e9, 1e9};
        const int repeats = std::max(20, int(4e7 / (l.value.size() + n)));
        auto body = [&](int t) {
            cpu_set_t set; CPU_ZERO(&set); CPU_SET(t, &set); pthread_setaffinity_np(pthread_self(), sizeof set, &set);
            owed[t].assign((size_t)(n - s.from[threads]) * 16 + 16, 0);
            const int lo = (long)n * t / threads, hi = (long)n * (t + 1) / threads;
            auto timed = [&](int kind, int count, auto&& f) {
                for (int block = 0; block < 5; block++) {
                    barrier.wait();
                    const double from = wall();
                    for (int r = 0; r < count; r++) f();
                    barrier.wait();
                    if (t == 0) least[kind] = std::min(least[kind], (wall() - from) / count);
                }
            };
            timed(0, repeats, [&] { for (int i = s.from[t]; i < s.from[t + 1]; i++) w1[i] = start[i]; if (t == 0) for (int i = s.from[threads]; i < n; i++) w1[i] = start[i]; sweep<1>(s, w1.data(), owed, t, barrier); });
            timed(1, repeats / 4, [&] { for (int i = s.from[t]; i < s.from[t + 1]; i++) for (int k = 0; k < 8; k++) w8[(size_t)i * 8 + k] = start[i]; if (t == 0) for (int i = s.from[threads]; i < n; i++) for (int k = 0; k < 8; k++) w8[(size_t)i * 8 + k] = start[i]; sweep<8>(s, w8.data(), owed, t, barrier); });
            timed(2, repeats / 4, [&] { for (int i = s.from[t]; i < s.from[t + 1]; i++) for (int k = 0; k < 16; k++) w16[(size_t)i * 16 + k] = start[i]; if (t == 0) for (int i = s.from[threads]; i < n; i++) for (int k = 0; k < 16; k++) w16[(size_t)i * 16 + k] = start[i]; sweep<16>(s, w16.data(), owed, t, barrier); });
            if (inverted) {
                timed(5, repeats, [&] { multiply<1>(z, l.inverse, in.data(), middle.data(), out.data(), t, barrier, threads == 1); });
                timed(6, repeats / 4, [&] { multiply<8>(z, l.inverse, in8.data(), middle.data(), out8.data(), t, barrier, threads == 1); });
            }
            timed(3, repeats, [&] {
                for (int r = lo; r < hi; r++) { double v = 0; for (int p = q.rows.start[r]; p < q.rows.start[r + 1]; p++) v += q.values[1][p] * x[q.rows.column[p]]; y[r] = v; }
                if (threads > 1) barrier.wait();
            });
            timed(4, repeats, [&] {                              // dots together, a barrier, updates, norm and the residual's part
                double* mine = part[t].data();
                for (int j = 0; j < basis; j++) mine[j] = dot(&y[lo], &c[j][lo], hi - lo);
                if (threads > 1) barrier.wait();
                double f[basis] = {};
                for (int j = 0; j < basis; j++) for (int k = 0; k < threads; k++) f[j] += part[k][j];
                for (int j = 0; j < basis; j++) for (int i = lo; i < hi; i++) y[i] -= 1e-9 * f[j] * c[j][i];
                mine[8] = dot(&y[lo], &y[lo], hi - lo);
                mine[9] = dot(&y[lo], &x[lo], hi - lo);
                if (threads > 1) barrier.wait();
                for (int i = lo; i < hi; i++) x[i] -= 1e-12 * part[0][9] * y[i];
                if (threads > 1) barrier.wait();
            });
        };
        std::vector<std::thread> pool;
        for (int t = 1; t < threads; t++) pool.emplace_back(body, t);
        body(0);
        for (auto& t : pool) t.join();
        // The answer by the factor's own steps against one plain sweep, and each lane with the single one.
        if (check.empty()) { check.assign(q.right[1].begin(), q.right[1].end()); plain.solve(check.data()); }
        double sum = 0, lanes = 0, size = 0;
        for (int i = 0; i < n; i++) { sum = std::max(sum, std::fabs(w1[i] - check[order[s.back[i]]])); size = std::max(size, std::fabs(check[i])); }
        sum /= size;
        for (int i = 0; i < n; i++) { for (int k = 0; k < 8; k++) lanes = std::max<double>(lanes, std::fabs(w8[(size_t)i * 8 + k] - w1[i])); for (int k = 0; k < 16; k++) lanes = std::max<double>(lanes, std::fabs(w16[(size_t)i * 16 + k] - w1[i])); }
        double wrong = 0;       // of the thinned inverse, against the sweep of the same L
        if (inverted) for (int k = 0; k < n; k++) wrong = std::max(wrong, std::fabs(out[k] - check[order[k]]) / size);
        std::printf("{\"n\": %d, \"entries_L\": %zu, \"entries_A\": %zu, \"levels\": %d, \"threads\": %d, \"top\": %.3f, \"worst_core\": %.3f, \"us\": {\"sweep\": %.2f, \"sweep_8\": %.2f, \"sweep_16\": %.2f, \"product\": %.2f, \"orthogonal_6\": %.2f, \"inverse\": %.2f, \"inverse_8\": %.2f}, \"entries_inverse\": %zu, \"inverse_off\": %.2g, \"off\": %.2g, \"lanes_apart\": %.2g}\n",
                    n, l.value.size(), q.values[1].size(), l.levels(), threads, s.top_share, s.worst_share, 1e6 * least[0], 1e6 * least[1], 1e6 * least[2], 1e6 * least[3], 1e6 * least[4], inverted ? 1e6 * least[5] : 0., inverted ? 1e6 * least[6] : 0., l.inverse_value.size(), wrong, sum, lanes);
        std::fflush(stdout);
    }
}
