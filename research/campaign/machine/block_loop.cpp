// What should lie next to what when one small block, its devices and a window of time steps are visited together?
//   block_loop <rounds> <steps> <transistors>...
// The circuit: inverters, one unknown each, that drive two others, so a block reads six transistors: two of its own (the
// drain row) and four whose gates it holds up (the gate's charge). Every transistor has a linear model of its own at every
// step, kept from an earlier visit. A visit solves the block at every step of the window, backward Euler from the step
// before, on the present waveforms of its neighbours. No transistor is evaluated: this is the work around the evaluations.
// All forms solve the same equations; the largest difference of their answers is printed, and counts.
#include "common.hpp"
#include <cmath>

const int T = 8;                                            // steps a vector
typedef double Eight __attribute__((vector_size(64), aligned(8)));
typedef float Eight4 __attribute__((vector_size(32), aligned(4)));
inline Eight wide(const float* p) { return __builtin_convertvector(*(const Eight4*)p, Eight); }

// A model against the source: the point (d g b), f (d b), g (dd dg db bd bb), q (d g b), c (d g b) x (d g b).
enum { at_d, at_g, at_b, f_d, f_b, q_d, q_g, q_b, g_dd, g_dg, g_db, g_bd, g_bb, c_dd, c_dg, c_db, c_gd, c_gg, c_gb, c_bd, c_bg, c_bb, fields };
struct Record352 { double at[4], v[40]; };                  // ci-relax-timed's: four terminals, all rows and columns, f g q c
struct Record192 { double v[24]; };                         // the 22 that are not redundant
struct Record128 { double v[8]; float s[16]; };             // the same with the 14 slopes in single precision
struct Tile { double v[fields][T]; };                       // eight steps of one transistor, a field a line
struct Tile4 { double v[8][T]; float s[14][T]; };
enum { r_a, r_b, r_qa, r_qb, r_in, r_cin, r_c1, r_c2, row_fields };
struct Row { double v[row_fields][T]; };                    // eight steps of one block's own equation: all six transistors summed

struct Net {
    int blocks, steps, groups;
    const double alpha = 1e12, wire = 2e-15, supply = 1.2;  // one over a step of 1 ps
    std::vector<int> input, reader;                         // the block before; two blocks after (their inverters)
    std::vector<double> first;                              // a node's charge before the window
    double *by_step, *by_node;                              // the same waveforms, [step][node] and [node][step]
    Record352* r352; Record192* r192; Record128* r128; Tile* tile; Tile4* tile4; Row* row;

    static double noise(uint64_t a) { a *= 0x9e3779b97f4a7c15ull; a ^= a >> 31; a *= 0xbf58476d1ce4e5b9ull; a ^= a >> 29; return (a >> 11) * 0x1p-53; }
    double wave(int node, int s) const { return node < 0 ? 0 : supply * (.5 + .5 * std::sin(.05 * s + 6.28 * noise(node + 77))); }

    Net(int transistors, int window, Pages pages) : blocks(transistors / 2), steps(window), groups(window / T) {
        Random random;
        input.resize(blocks); reader.assign(2 * blocks, -1); first.resize(blocks);
        std::vector<int> held(blocks);
        for (int b = 0; b < blocks; b++) {                  // read a near node that still has room; else itself, a ring of one
            int from = b;
            for (int t = 0; t < 40; t++) { const int c = std::max<int>(0, b - 1 - random() % 64); if (held[c] < 2 && c != b) { from = c; break; } }
            if (from == b) for (int c = std::max(0, b - 200); c < blocks; c++) if (c != b && held[c] < 2) { from = c; break; }
            input[b] = from; reader[2 * from + held[from]++] = b;
        }
        for (int b = 0; b < blocks; b++) for (int k = 0; k < 2; k++) if (reader[2 * b + k] < 0) reader[2 * b + k] = b;
        const size_t models = (size_t)2 * blocks * steps;
        by_step = make<double>((size_t)steps * blocks, pages); by_node = make<double>((size_t)steps * blocks, pages);
        r352 = make<Record352>(models, pages); r192 = make<Record192>(models, pages); r128 = make<Record128>(models, pages);
        tile = make<Tile>(models / T, pages); tile4 = make<Tile4>(models / T, pages); row = make<Row>((size_t)blocks * groups, pages);
        for (int i = 0; i < 2 * blocks; i++) for (int s = 0; s < steps; s++) {
            const int b = i / 2;
            const double source = i & 1 ? supply : 0;
            double m[fields];
            auto r = [&, k = 0]() mutable { return noise(((uint64_t)i * 64 + s) * 64 + k++); };
            m[at_d] = wave(b, s) - source + 2e-3 * (r() - .5); m[at_g] = wave(input[b], s) - source + 2e-3 * (r() - .5); m[at_b] = 0;
            m[f_d] = 1e-4 * (r() - .5); m[f_b] = 1e-12 * r(); m[g_dd] = 1e-4 * (1 + r()); m[g_dg] = 4e-4 * r(); m[g_db] = 5e-5 * r(); m[g_bd] = -1e-12; m[g_bb] = 1e-12;
            for (int c = 0; c < 3; c++) for (int d = 0; d < 3; d++) m[c_dd + 3 * c + d] = c == d ? 6e-16 * (1 + r()) : -2e-16 * r();
            for (int c = 0; c < 3; c++) m[q_d + c] = m[c_dd + 4 * c] * m[at_d + c];
            for (int f = c_dd; f < fields; f++) m[f] = (float)m[f];     // so that the forms in single precision solve the same circuit
            for (int f = g_dd; f <= g_bb; f++) m[f] = (float)m[f];
            const size_t j = (size_t)i * steps + s;
            Tile& t = tile[j / T]; Tile4& u = tile4[j / T];
            for (int f = 0; f < fields; f++) { r192[j].v[f] = t.v[f][s % T] = m[f]; if (f < 8) r128[j].v[f] = u.v[f][s % T] = m[f]; else r128[j].s[f - 8] = u.s[f - 8][s % T] = m[f]; }
            // Terminals d g s b: the source's row and column are minus the others' sums.
            Record352& big = r352[j];
            const int g_of[3][3] = {{g_dd, g_dg, g_db}, {-1, -1, -1}, {g_bd, -1, g_bb}}, place[3] = {0, 1, 3};
            double *f = big.v, *g = big.v + 4, *q = big.v + 20, *c = big.v + 24;
            big.at[0] = m[at_d] + source; big.at[1] = m[at_g] + source; big.at[2] = source; big.at[3] = source + m[at_b];
            for (int x = 0; x < 3; x++) {
                const double cur = x == 0 ? m[f_d] : x == 2 ? m[f_b] : 0;
                f[place[x]] = cur; f[2] -= cur; q[place[x]] = m[q_d + x]; q[2] -= m[q_d + x];
                for (int y = 0; y < 3; y++) {
                    const double gg = g_of[x][y] < 0 ? 0 : m[g_of[x][y]], cc = m[c_dd + 3 * x + y];
                    g[4 * place[x] + place[y]] = gg; g[4 * place[x] + 2] -= gg; g[8 + place[y]] -= gg; g[10] += gg;
                    c[4 * place[x] + place[y]] = cc; c[4 * place[x] + 2] -= cc; c[8 + place[y]] -= cc; c[10] += cc;
                }
            }
        }
        for (int b = 0; b < blocks; b++) first[b] = 3e-15 * wave(b, 0);
        reset();
        for (int b = 0; b < blocks; b++) build(b, [&](int i, int g, int f) { return *(const Eight*)tile[(size_t)i * groups + g].v[f]; });
    }
    void reset() { for (int b = 0; b < blocks; b++) for (int s = 0; s < steps; s++) by_step[(size_t)s * blocks + b] = by_node[(size_t)b * steps + s] = wave(b, s); }
    static double source(int k) { return k & 1 ? 1.2 : 0; }

    // ---- one step after another, a record a transistor and step ----
    template <bool Ahead> double visit_352(int b) {
        double charge = first[b], moved = 0;
        const int own[2] = {2 * b, 2 * b + 1}, held[4] = {2 * reader[2 * b], 2 * reader[2 * b] + 1, 2 * reader[2 * b + 1], 2 * reader[2 * b + 1] + 1};
        for (int s = 0; s < steps; s++) {
            double* x = by_step + (size_t)s * blocks;
            if (Ahead && s + 1 < steps) for (int i : {own[0], own[1], held[0], held[1], held[2], held[3]}) for (int l = 0; l < 6; l++) __builtin_prefetch((const char*)&r352[(size_t)i * steps + s + 1] + 64 * l);
            const double y = x[b];
            double f = 0, q = wire * y, g = 0, c = wire;
            auto part = [&](int i, int row, double gate, double drain) {
                const Record352& m = r352[(size_t)i * steps + s];
                const double d0 = drain - m.at[0], d1 = gate - m.at[1], d2 = source(i) - m.at[2], d3 = source(i) - m.at[3];
                const double *gg = m.v + 4 + 4 * row, *cc = m.v + 24 + 4 * row;
                f += m.v[row] + gg[0] * d0 + gg[1] * d1 + gg[2] * d2 + gg[3] * d3; g += gg[row];
                q += m.v[20 + row] + cc[0] * d0 + cc[1] * d1 + cc[2] * d2 + cc[3] * d3; c += cc[row];
            };
            for (int i : own) part(i, 0, x[input[b]], y);
            for (int i : held) part(i, 1, y, x[i / 2]);
            const double u = -(f + alpha * (q - charge)) / (g + alpha * c);
            x[b] = y + u; charge = q + c * u; moved = std::max(moved, std::fabs(u));
        }
        return moved;
    }
    // The same on the numbers that are not redundant; `get(i, s, f)` reads one.
    template <class Get> double visit_records(int b, Get get) {
        double charge = first[b], moved = 0;
        const int own[2] = {2 * b, 2 * b + 1}, held[4] = {2 * reader[2 * b], 2 * reader[2 * b] + 1, 2 * reader[2 * b + 1], 2 * reader[2 * b + 1] + 1};
        for (int s = 0; s < steps; s++) {
            double* x = by_step + (size_t)s * blocks;
            const double y = x[b];
            double f = 0, q = wire * y, g = 0, c = wire;
            for (int i : own) {
                const double d = y - source(i) - get(i, s, at_d), e = x[input[b]] - source(i) - get(i, s, at_g), h = -get(i, s, at_b), slope = get(i, s, g_dd), cap = get(i, s, c_dd);
                f += get(i, s, f_d) + slope * d + get(i, s, g_dg) * e + get(i, s, g_db) * h; g += slope;
                q += get(i, s, q_d) + cap * d + get(i, s, c_dg) * e + get(i, s, c_db) * h; c += cap;
            }
            for (int i : held) {
                const double d = x[i / 2] - source(i) - get(i, s, at_d), e = y - source(i) - get(i, s, at_g), h = -get(i, s, at_b), cap = get(i, s, c_gg);
                q += get(i, s, q_g) + get(i, s, c_gd) * d + cap * e + get(i, s, c_gb) * h; c += cap;
            }
            const double u = -(f + alpha * (q - charge)) / (g + alpha * c);
            x[b] = y + u; charge = q + c * u; moved = std::max(moved, std::fabs(u));
        }
        return moved;
    }
    // ---- eight steps at once: all that does not depend on the step before in vectors, then the short chain ----
    // At node voltage y the row is a + b y + alpha (qa + qb y), everything a neighbour does inside a and qa.
    double chain(int b, int g, Eight a, Eight slope, Eight qa, Eight qb, double& charge) const {
        double* x = by_node + (size_t)b * steps + T * g;
        const Eight over = 1 / (slope + alpha * qb), base = -(a + alpha * qa) * over, gain = alpha * over, keep = qa + qb * base, pass = qb * gain;
        Eight before;
        for (int s = 0; s < T; s++) { before[s] = charge; charge = keep[s] + pass[s] * charge; }
        const Eight y = base + gain * before, u = y - *(Eight*)x;
        *(Eight*)x = y;
        double most = 0;
        for (int s = 0; s < T; s++) most = std::max(most, std::fabs(u[s]));
        return most;
    }
    template <class Get> void sum(int b, int g, Get get, Eight& a, Eight& slope, Eight& qa, Eight& qb, Eight* row_) const {
        a = slope = qa = Eight{}; qb = wire + Eight{};
        Eight gin{}, cin{}, c[2] = {};
        for (int i : {2 * b, 2 * b + 1}) {
            const Eight d = -source(i) - get(i, g, at_d), e = -source(i) - get(i, g, at_g), h = -get(i, g, at_b), dd = get(i, g, g_dd), dg = get(i, g, g_dg), cd = get(i, g, c_dd), cg = get(i, g, c_dg);
            a += get(i, g, f_d) + dd * d + dg * e + get(i, g, g_db) * h; slope += dd; gin += dg;
            qa += get(i, g, q_d) + cd * d + cg * e + get(i, g, c_db) * h; qb += cd; cin += cg;
        }
        for (int k = 0; k < 2; k++) for (int j = 0; j < 2; j++) {
            const int i = 2 * reader[2 * b + k] + j;
            const Eight d = -source(i) - get(i, g, at_d), e = -source(i) - get(i, g, at_g), h = -get(i, g, at_b), gd = get(i, g, c_gd), gg = get(i, g, c_gg);
            qa += get(i, g, q_g) + gd * d + gg * e + get(i, g, c_gb) * h; qb += gg; c[k] += gd;
        }
        row_[0] = gin; row_[1] = cin; row_[2] = c[0]; row_[3] = c[1];
    }
    const Eight& wave_of(int node, int g) const { return *(const Eight*)(by_node + (size_t)node * steps + T * g); }
    double finish(int b, int g, Eight a, Eight slope, Eight qa, Eight qb, const Eight* r, double& charge) const {
        a += r[0] * wave_of(input[b], g);
        qa += r[1] * wave_of(input[b], g) + r[2] * wave_of(reader[2 * b], g) + r[3] * wave_of(reader[2 * b + 1], g);
        return chain(b, g, a, slope, qa, qb, charge);
    }
    template <class Get> double visit_tiles(int b, Get get) const {
        double charge = first[b], moved = 0;
        for (int g = 0; g < groups; g++) { Eight a, s, qa, qb, r[4]; sum(b, g, get, a, s, qa, qb, r); moved = std::max(moved, finish(b, g, a, s, qa, qb, r, charge)); }
        return moved;
    }
    // ---- the block's own row, summed once, summed again only when a transistor was evaluated ----
    template <class Get> void build(int b, Get get) {
        for (int g = 0; g < groups; g++) {
            Eight a, s, qa, qb, r[4];
            sum(b, g, get, a, s, qa, qb, r);
            Row& to = row[(size_t)b * groups + g];
            const Eight all[row_fields] = {a, s, qa, qb, r[0], r[1], r[2], r[3]};
            std::memcpy(&to, all, sizeof to);
        }
    }
    double visit_row(int b) const {
        double charge = first[b], moved = 0;
        for (int g = 0; g < groups; g++) { const Eight* r = (const Eight*)&row[(size_t)b * groups + g]; moved = std::max(moved, finish(b, g, r[r_a], r[r_b], r[r_qa], r[r_qb], r + r_in, charge)); }
        return moved;
    }
};

int main(int argc, char** argv) {
    if (argc < 4) return 2;
    static_assert(sizeof(Record352) == 352 && sizeof(Record192) == 192 && sizeof(Record128) == 128 && sizeof(Tile) == 1408 && sizeof(Tile4) == 960 && sizeof(Row) == 512);
    const int rounds = std::atoi(argv[1]), steps = std::atoi(argv[2]);
    if (steps % T) return 2;
    for (int a = 3; a < argc; a++) for (Pages pages : {Pages::small, Pages::huge}) {
        const int n = std::atoi(argv[a]);
        Net net(n, steps, pages);
        const int inner = std::max(1, 3000000 / (n * steps));
        Table t;
        std::vector<double> answer;
        double apart = 0, sink = 0;
        auto time = [&](const char* name, bool node_major, auto visit) {
            net.reset();
            const double s = now_ns();
            for (int q = 0; q < inner; q++) for (int b = 0; b < net.blocks; b++) sink += visit(b);
            t.add(name, (now_ns() - s) / ((double)inner * net.blocks * steps));
            std::vector<double> got((size_t)net.blocks * steps);
            for (int b = 0; b < net.blocks; b++) for (int k = 0; k < steps; k++) got[(size_t)b * steps + k] = node_major ? net.by_node[(size_t)b * steps + k] : net.by_step[(size_t)k * net.blocks + b];
            if (answer.empty()) answer = got;
            for (size_t j = 0; j < got.size(); j++) apart = std::max(apart, std::fabs(got[j] - answer[j]));
        };
        for (int r = 0; r < rounds; r++) {
            time("records of 352 bytes, by step", false, [&](int b) { return net.visit_352<false>(b); });
            time("the same, next step fetched ahead", false, [&](int b) { return net.visit_352<true>(b); });
            time("records of 192 bytes", false, [&](int b) { return net.visit_records(b, [&](int i, int s, int f) { return net.r192[(size_t)i * steps + s].v[f]; }); });
            time("records of 128 bytes, slopes single", false, [&](int b) { return net.visit_records(b, [&](int i, int s, int f) { const Record128& m = net.r128[(size_t)i * steps + s]; return f < 8 ? m.v[f] : (double)m.s[f - 8]; }); });
            time("tiles of 8 steps", true, [&](int b) { return net.visit_tiles(b, [&](int i, int g, int f) { return *(const Eight*)net.tile[(size_t)i * net.groups + g].v[f]; }); });
            time("tiles of 8 steps, slopes single", true, [&](int b) { return net.visit_tiles(b, [&](int i, int g, int f) { const Tile4& m = net.tile4[(size_t)i * net.groups + g]; return f < 8 ? *(const Eight*)m.v[f] : wide(m.s[f - 8]); }); });
            time("the block's row, summed before", true, [&](int b) { return net.visit_row(b); });
            time("the block's row, summed at every visit", true, [&](int b) { net.build(b, [&](int i, int g, int f) { return *(const Eight*)net.tile[(size_t)i * net.groups + g].v[f]; }); return net.visit_row(b); });
        }
        char title[256];
        std::snprintf(title, sizeof title, "BLOCKS %d transistors, %d steps, %s pages: ns a block and step (six transistors read); answers apart by %.1e V%s", n, steps, pages == Pages::huge ? "2 MB" : "4 kB", apart, sink < 0 ? "!" : "");
        t.print(title);
        for (void* p : {(void*)net.by_step, (void*)net.by_node, (void*)net.r352, (void*)net.r192, (void*)net.r128, (void*)net.tile, (void*)net.tile4, (void*)net.row}) std::free(p);
    }
}
