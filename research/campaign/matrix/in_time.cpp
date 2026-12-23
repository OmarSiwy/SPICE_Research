// One application of the coupled window (cg-couple, by=block) on a processor: 32 steps of the circuit at once, a row's steps
// side by side in a vector, the rows cut among the cores. Each core's share is run alone, over and over, as it would lie in
// that core's own cache; the slowest share is the time of an application but for barriers and lines fetched from other cores.
//
//   in_time <dump> <cores,cores,...> <directions a round>
//
// A share does: the blocks of two unknowns solved down all steps with the trapezoidal memory; G x and C x and that memory; the
// orthogonalisation against the directions before; the test. `off`: the same against plain loops in f64.
#include "common.hpp"
#include <chrono>
#include <cstring>
#include <random>

static double now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
constexpr int W = 32;
typedef float Steps __attribute__((vector_size(4 * W)));
typedef float Lanes __attribute__((vector_size(64)));          // sixteen rows at one step

struct Window {
    int n; const Rows& rows;
    std::vector<Steps> G, C;            // an entry's value at every step
    alignas(64) float a[W];             // the coefficient of each step: i(k) = a(k) (q(k) - q(k-1)) - i(k-1)
};

// Sixteen rows of `Steps` turned to W of `Lanes`, and back.
static void turn(const float* in, float* out, int rows) { for (int r = 0; r < rows; r++) for (int k = 0; k < W; k++) out[k * 16 + r] = in[r * W + k]; }
static void turn_back(const float* in, float* out, int rows) { for (int r = 0; r < rows; r++) for (int k = 0; k < W; k++) out[r * W + k] = in[k * 16 + r]; }

// y = A x of the window, rows lo to hi: y(k) = G(k) x(k) + i(k).
static void product(const Window& w, const Steps* x, Steps* y, int lo, int hi) {
    alignas(64) float g[16 * W], q[16 * W], gt[16 * W], qt[16 * W];
    for (int r = lo; r < hi; r += 16) {
        const int rows = std::min(16, hi - r);
        for (int l = 0; l < rows; l++) {
            Steps sg = {}, sq = {};
            for (int p = w.rows.start[r + l]; p < w.rows.start[r + l + 1]; p++) { const Steps& v = x[w.rows.column[p]]; sg += w.G[p] * v; sq += w.C[p] * v; }
            std::memcpy(g + l * W, &sg, sizeof sg); std::memcpy(q + l * W, &sq, sizeof sq);
        }
        turn(g, gt, rows); turn(q, qt, rows);
        Lanes before = {}, current = {};
        for (int k = 0; k < W; k++) {
            Lanes now_q, now_g;
            std::memcpy(&now_q, qt + 16 * k, 64); std::memcpy(&now_g, gt + 16 * k, 64);
            current = w.a[k] * (now_q - before) - current;
            before = now_q;
            now_g += current;
            std::memcpy(gt + 16 * k, &now_g, 64);
        }
        turn_back(gt, g, rows);
        std::memcpy((void*)&y[r], g, sizeof(Steps) * rows);
    }
}

// Blocks (2j, 2j + 1): M(k) x(k) = r(k) - memory, M(k) = G + a(k) C on the block; `inverse` its four entries, `c` those of C.
struct Blocks {
    int n;
    std::vector<Lanes> inverse, c;      // [group of 32 rows][step][4]
    void build(const Window& w) {
        n = w.n;
        const int groups = (n + 31) / 32;
        inverse.assign((size_t)groups * W * 4, Lanes{}); c.assign((size_t)groups * W * 4, Lanes{});
        auto entry = [&](const std::vector<Steps>& v, int i, int j, int k) -> double {
            if (i >= n || j >= n) return &v == &w.G && i == j ? 1 : 0;
            for (int p = w.rows.start[i]; p < w.rows.start[i + 1]; p++) if (w.rows.column[p] == j) return v[p][k];
            return 0;
        };
        for (int g = 0; g < groups; g++) for (int l = 0; l < 16; l++) for (int k = 0; k < W; k++) {
            const int i = g * 32 + 2 * l;
            double m[4], q[4];
            for (int e = 0; e < 4; e++) { q[e] = entry(w.C, i + e / 2, i + e % 2, k); m[e] = entry(w.G, i + e / 2, i + e % 2, k) + w.a[k] * q[e]; }
            const double d = m[0] * m[3] - m[1] * m[2];
            const double v[4] = {m[3] / d, -m[1] / d, -m[2] / d, m[0] / d};
            for (int e = 0; e < 4; e++) { inverse[((size_t)g * W + k) * 4 + e][l] = float(v[e]); c[((size_t)g * W + k) * 4 + e][l] = float(q[e]); }
        }
    }
    void solve(const Window& w, const Steps* r, Steps* x, int lo, int hi) const {      // lo a multiple of 32
        alignas(64) float t[2][16 * W];
        for (int at = lo; at < hi; at += 32) {
            const int rows = std::min(32, hi - at);
            std::memset(t, 0, sizeof t);
            for (int i = 0; i < rows; i++) { alignas(64) float v[W]; std::memcpy(v, &r[at + i], sizeof v); float* to = t[i & 1] + (i >> 1); for (int k = 0; k < W; k++) to[16 * k] = v[k]; }
            Lanes q0 = {}, q1 = {}, i0 = {}, i1 = {};
            const Lanes *m = &inverse[(size_t)(at / 32) * W * 4], *cc = &c[(size_t)(at / 32) * W * 4];
            for (int k = 0; k < W; k++, m += 4, cc += 4) {
                Lanes b0, b1;
                std::memcpy(&b0, t[0] + 16 * k, 64); std::memcpy(&b1, t[1] + 16 * k, 64);
                b0 += w.a[k] * q0 + i0; b1 += w.a[k] * q1 + i1;
                const Lanes x0 = m[0] * b0 + m[1] * b1, x1 = m[2] * b0 + m[3] * b1, n0 = cc[0] * x0 + cc[1] * x1, n1 = cc[2] * x0 + cc[3] * x1;
                i0 = w.a[k] * (n0 - q0) - i0; i1 = w.a[k] * (n1 - q1) - i1;
                q0 = n0; q1 = n1;
                std::memcpy(t[0] + 16 * k, &x0, 64); std::memcpy(t[1] + 16 * k, &x1, 64);
            }
            for (int i = 0; i < rows; i++) { alignas(64) float v[W]; const float* from = t[i & 1] + (i >> 1); for (int k = 0; k < W; k++) v[k] = from[16 * k]; std::memcpy((void*)&x[at + i], v, sizeof v); }
        }
    }
};

static double dot(const float* a, const float* b, long m) {
    double all = 0;
    for (long at = 0; at < m; at += 1024) { float t[32] = {}; const long to = std::min(m, at + 1024); for (long i = at; i < to; i += 32) for (int k = 0; k < 32; k++) t[k] += a[i + k] * b[i + k]; for (float v : t) all += v; }
    return all;
}
static void add(float* y, float f, const float* v, long m) { for (long i = 0; i < m; i++) y[i] += f * v[i]; }

int main(int argc, char** argv) {
    if (argc < 4) stop("in_time <dump> <cores,cores,...> <directions a round>");
    const Sequence s = read_sequence(argv[1]);
    const int n = s.rows.n, most = std::atoi(argv[3]);
    std::mt19937 random(1);
    std::uniform_real_distribution<float> spread(0.95f, 1.05f);
    Window w{n, s.rows, {}, {}, {}};
    // The dump holds G + a C: four fifths are put to C, and every step gets values of its own. The work is the same.
    w.G.resize(s.rows.column.size()); w.C.resize(s.rows.column.size());
    for (int k = 0; k < W; k++) w.a[k] = 2e11f * spread(random);
    for (size_t p = 0; p < w.G.size(); p++) for (int k = 0; k < W; k++) { const float v = float(s.values.back()[p]); w.G[p][k] = .2f * v * spread(random); w.C[p][k] = .8f * v / 2e11f * spread(random); }
    Blocks blocks;
    blocks.build(w);
    std::vector<Steps> r(n + 32), z(n + 32), y(n + 32);
    std::vector<std::vector<Steps>> old(2 * most, std::vector<Steps>(n + 32));
    for (int i = 0; i < n; i++) for (int k = 0; k < W; k++) { r[i][k] = spread(random) - 1; for (auto& v : old) v[i][k] = spread(random) - 1; }
    // Against plain loops.
    blocks.solve(w, r.data(), z.data(), 0, n);
    product(w, z.data(), y.data(), 0, n);
    double off = 0, size = 0;
    for (int i = 0; i < n; i++) {
        double q1 = 0, c1 = 0;
        for (int k = 0; k < W; k++) {
            double g = 0, q = 0;
            for (int p = s.rows.start[i]; p < s.rows.start[i + 1]; p++) { const double v = z[s.rows.column[p]][k]; g += w.G[p][k] * v; q += w.C[p][k] * v; }
            c1 = w.a[k] * (q - q1) - c1; q1 = q;
            off = std::max(off, std::fabs(g + c1 - y[i][k])); size = std::max(size, std::fabs(g + c1));
        }
    }
    // The blocks' own system: M z = r with the block's entries alone.
    double block_off = 0, block_size = 0;
    for (int i = 0; i < n; i++) {
        double q1 = 0, c1 = 0;
        const int mate = i ^ 1;
        for (int k = 0; k < W; k++) {
            double g = 0, q = 0;
            for (int p = s.rows.start[i]; p < s.rows.start[i + 1]; p++) if (s.rows.column[p] == i || s.rows.column[p] == mate) { const double v = z[s.rows.column[p]][k]; g += w.G[p][k] * v; q += w.C[p][k] * v; }
            c1 = w.a[k] * (q - q1) - c1; q1 = q;
            block_off = std::max(block_off, std::fabs(g + c1 - r[i][k])); block_size = std::max(block_size, std::fabs((double)r[i][k]));
        }
    }
    std::printf("%s: %d unknowns, %zu entries, %d steps; off: product %.1e, blocks %.1e\n", argv[1], n, w.G.size(), W, off / size, block_off / block_size);
    std::string list = argv[2];
    for (char* word = std::strtok(&list[0], ","); word; word = std::strtok(nullptr, ",")) {
        const int cores = std::atoi(word);
        double slowest[4] = {}, all = 0, sum = 0;
        for (int c = 0; c < cores; c++) {
            auto cut = [&](int t) { return t == cores ? n : int(std::lower_bound(s.rows.start.begin(), s.rows.start.end(), (long)s.rows.column.size() * t / cores) - s.rows.start.begin()) / 32 * 32; };
            const int lo = cut(c), hi = cut(c + 1);
            const long m = (long)(hi - lo) * W;
            std::vector<double> part[4];
            volatile double keep = 0;
            for (int turn_ = 0; turn_ < 60; turn_++) {
                const double t0 = now();
                blocks.solve(w, r.data(), z.data(), lo, hi);
                const double t1 = now();
                product(w, z.data(), y.data(), lo, hi);
                const double t2 = now();
                const int k = turn_ % most;          // as many earlier directions as a round has on average
                double v = 0;
                float* mine = (float*)&y[lo];
                for (int j = 0; j < k; j++) v += dot(mine, (float*)&old[2 * j][lo], m);
                for (int j = 0; j < k; j++) add(mine, 1e-9f, (float*)&old[2 * j][lo], m);
                v += dot(mine, mine, m) + dot(mine, (float*)&r[lo], m);
                for (long i = 0; i < m; i++) mine[i] *= .999f;
                add((float*)&r[lo], 1e-12f, mine, m);
                const double t3 = now();
                float worst = 0;
                const float* q = (float*)&z[lo];
#pragma GCC ivdep
                for (long i = 0; i < m; i++) worst += std::fabs(q[i]);
                keep = keep + v + worst;
                const double t4 = now();
                if (turn_ >= 2 * most) for (int e = 0; e < 4; e++) part[e].push_back(1e6 * (e == 0 ? t1 - t0 : e == 1 ? t2 - t1 : e == 2 ? t3 - t2 : t4 - t3));
            }
            double whole = 0, mean[4];
            for (int e = 0; e < 4; e++) { mean[e] = 0; std::sort(part[e].begin(), part[e].end()); if (e == 2) { for (double v : part[e]) mean[e] += v / part[e].size(); } else mean[e] = part[e][part[e].size() / 2]; whole += mean[e]; }
            sum += whole;
            if (whole > all) { all = whole; std::copy(mean, mean + 4, slowest); }
        }
        std::printf("  %2d cores: slowest share %.1f us an application (blocks %.1f, products %.1f, orthogonalisation %.1f, test %.1f); mean %.1f\n", cores, all, slowest[0], slowest[1], slowest[2], slowest[3], sum / cores);
    }
}
