// The device stage around the straight-line BSIM4, one core: where a transistor's time goes and what each memory idea is worth.
//   evaluate_loop <cards.txt> <what> <rounds> <transistors>...
// what: split   the core's three passes over a chunk (gather, limit, kernel, carry), each timed apart, at widths 8, 4, 2, 1
//       shape   the same work in other orders and places: one loop a block of 8, tiles, 16 bytes off a line, chunk lengths
//       memory  columns past the cache: huge pages, write prefetch, streaming stores
//       mixed   n and p cards in one vector against a list a card, on short lists
//       volts   the kernel at tens of volts, with and without flushing subnormals
// The circuit is a chain of inverters: half n, half p, terminals of neighbours, 19 outputs a transistor; then every matrix
// slot and right-hand side is summed from the outputs, as the core's pull does, because the place of an output is paid for
// there too.
#include "common.hpp"
#include <cmath>
#include <map>

typedef const double* const* In;
typedef double* const* Out;
extern "C" {
extern const size_t constant_count, input_count, output_count;
#define WIDTH(w) void transient_##w(const double*, In, Out, size_t); void limit_##w(const double*, In, Out, size_t);
WIDTH(1) WIDTH(2) WIDTH(4) WIDTH(8)
void two_8(const double*, const double*, uint8_t, In, Out, size_t);
void lane_8(const double*, In, Out, size_t);
size_t card_words(); void card_init(double*); int card_set(double*, const char*, double); int card_finish(double*); int card_kernel(double*); const double* card_table(const double*);
}
typedef void (*Body)(const double*, In, Out, size_t);
static Body transient_of(int w) { return w == 8 ? transient_8 : w == 4 ? transient_4 : w == 2 ? transient_2 : transient_1; }
static Body limit_of(int w) { return w == 8 ? limit_8 : w == 4 ? limit_4 : w == 2 ? limit_2 : limit_1; }
typedef double Eight __attribute__((vector_size(64), aligned(8)));
#ifdef __AVX512F__
static void stream(double* to, const double* from) { _mm512_stream_pd(to, _mm512_load_pd(from)); }
#else
static void stream(double* to, const double* from) { _mm256_stream_pd(to, _mm256_load_pd(from)); _mm256_stream_pd(to + 4, _mm256_load_pd(from + 4)); }
#endif

const int outs = 19, most_in = 16;                          // checked against the kernel's own counts in main
// The order of a kernel's outputs: f d b, g dd dg db bd bb, q d g b, c (d g b) x (d g b).
const int g_row[5] = {0, 0, 0, 3, 3}, g_column[5] = {0, 1, 3, 0, 3};

static const double* table_of[2];

// One card's batch, as the core lays it out: a column a field, `count` long.
struct Batch {
    const double* k;
    size_t count;
    const uint32_t* entry[4];
    double *x[4], *point[4], *one, *zero, *out[outs];
};
struct Chain {
    size_t n, nodes;
    std::vector<double> v, w;                               // two iterates, a few tens of millivolts apart
    std::vector<uint32_t> entry;
    Batch batch[2];
    double* cells;
    size_t cell_count, stride;
    // The pull: per slot its cells and signs.
    std::vector<uint32_t> start, cell[2];                   // [0] for columns, [1] for tiles
    std::vector<double> sign, sum;

    Chain(size_t transistors, size_t offset, Pages pages, double volts = 1.2) : n(transistors / 2 * 2) {
        const size_t each = n / 2, inverters = each;
        nodes = inverters + 3;                              // input, outputs, vdd, ground
        const uint32_t vdd = inverters + 1, ground = inverters + 2;
        Random random;
        v.resize(nodes); w.resize(nodes);
        for (size_t j = 0; j < nodes; j++) { v[j] = random() % 3 ? (random() % 2 ? volts : 0) + .01 * random.unit() : volts * random.unit(); w[j] = v[j] + .05 * (random.unit() - .5); }
        v[vdd] = w[vdd] = volts; v[ground] = w[ground] = 0;
        entry.resize(8 * each);
        stride = (each + 7) / 8 * 8;
        cell_count = 2 * outs * stride;
        cells = make<double>(cell_count, pages, offset);
        double* planes = make<double>(2 * 10 * stride, pages, offset);
        for (int card = 0; card < 2; card++) {
            Batch& b = batch[card];
            b.k = table_of[card];
            b.count = each;
            uint32_t* e = &entry[card * 4 * each];
            for (size_t i = 0; i < each; i++) { e[i] = i + 1; e[each + i] = i; e[2 * each + i] = e[3 * each + i] = card ? vdd : ground; }
            for (int t = 0; t < 4; t++) { b.entry[t] = e + t * each; b.x[t] = planes + (card * 10 + t) * stride; b.point[t] = planes + (card * 10 + 4 + t) * stride; }
            b.one = planes + (card * 10 + 8) * stride;
            b.zero = planes + (card * 10 + 9) * stride;
            for (size_t i = 0; i < stride; i++) b.one[i] = 1;
            for (int o = 0; o < outs; o++) b.out[o] = cells + (card * outs + o) * stride;
            for (int t = 0; t < 4; t++) for (size_t i = 0; i < each; i++) b.point[t][i] = v[b.entry[t][i]];
        }
        // Slots by inverter: residual and charge of its output, G and C on, before and after the diagonal.
        std::vector<std::vector<std::pair<uint32_t, double>>> slot(8 * (inverters + 2));
        auto put = [&](size_t node, int kind, int card, int o, size_t i) { slot[8 * node + kind].push_back({(uint32_t)((card * outs + o) * stride + i), 1}); };
        for (int card = 0; card < 2; card++) for (size_t i = 0; i < each; i++) {
            put(i + 1, 0, card, 0, i); put(i + 1, 1, card, 7, i); put(i, 1, card, 8, i);    // f_d; q_d; q_g
            put(i + 1, 2, card, 2, i); put(i + 1, 3, card, 3, i);                           // g_dd, g_dg
            put(i + 1, 4, card, 10, i); put(i + 1, 5, card, 11, i);                         // c_dd, c_dg
            put(i, 4, card, 14, i); put(i, 6, card, 13, i);                                 // c_gg, c_gd
        }
        start = {0};
        for (auto& s : slot) { for (auto& [c, g] : s) {
            cell[0].push_back(c);
            const size_t column = c / stride, i = c % stride;       // the same output in tiles: block, output, lane
            cell[1].push_back(((column / outs) * stride + i / 8 * 8) * outs + column % outs * 8 + i % 8);
            sign.push_back(g); }
            start.push_back(cell[0].size()); }
        sum.resize(slot.size());
    }
    void pull(int form) {
        const uint32_t* c = cell[form].data();
        for (size_t s = 0; s + 1 < start.size(); s++) { double t = 0; for (uint32_t j = start[s]; j < start[s + 1]; j++) t += sign[j] * cells[c[j]]; sum[s] = t; }
    }
};

struct Ticks { double gather = 0, limit = 0, kernel = 0, rest = 0, carry = 0, pull = 0; };

// The least width that holds what is left, padded with the last element: the core's `rest`.
static void rest(Body* at_width, int inputs, int outputs, const double* k, In in, Out out, size_t at, size_t count, int width) {
    int w = width;
    while (w > 1 && (int)count <= w / 2) w /= 2;
    Body body = w == 8 ? at_width[3] : w == 4 ? at_width[2] : w == 2 ? at_width[1] : at_width[0];
    if ((int)count == w) return body(k, in, out, at);
    alignas(64) double held[most_in][8], made[outs][8];
    const double* i2[most_in]; double* o2[outs];
    for (int j = 0; j < inputs; j++) { for (int l = 0; l < w; l++) held[j][l] = in[j][at + std::min<size_t>(l, count - 1)]; i2[j] = held[j]; }
    for (int j = 0; j < outputs; j++) o2[j] = made[j];
    body(k, i2, o2, 0);
    for (int j = 0; j < outputs; j++) std::memcpy(out[j] + at, made[j], count * 8);
}

template <int W> static void carry(const Batch& b, size_t from, size_t to) {   // f += g (iterate - point), against the source
    typedef double V __attribute__((vector_size(8 * W), aligned(8)));
    for (int g = 0; g < 5; g++) {
        double* f = b.out[g_row[g] == 0 ? 0 : 1];
        const double *p = b.out[2 + g], *x = b.x[g_column[g]], *y = b.point[g_column[g]], *xs = b.x[2], *ys = b.point[2];
        size_t i = from;
        for (; i + W <= to; i += W) *(V*)(f + i) += *(const V*)(p + i) * ((*(const V*)(x + i) - *(const V*)(y + i)) - (*(const V*)(xs + i) - *(const V*)(ys + i)));
        for (; i < to; i++) f[i] += p[i] * ((x[i] - y[i]) - (xs[i] - ys[i]));
    }
}

// The core: gather the batch; then chunk by chunk limit, evaluate, carry.
static Body transients[4] = {transient_1, transient_2, transient_4, transient_8}, limits[4] = {limit_1, limit_2, limit_4, limit_8};
static void as_core(const Batch& b, const double* v, int width, size_t chunk, Ticks* t) {
    const uint64_t t0 = __rdtsc();
    for (int k = 0; k < 4; k++) { const uint32_t* e = b.entry[k]; double* x = b.x[k]; for (size_t i = 0; i < b.count; i++) x[i] = v[e[i]]; }
    if (t) t->gather += __rdtsc() - t0;
    const double* limited[9] = {b.x[0], b.x[1], b.x[2], b.x[3], b.point[0], b.point[1], b.point[2], b.point[3], b.one};
    const double* in[most_in] = {b.point[0], b.point[1], b.point[2], b.point[3], b.one};
    for (int j = 5; j < most_in; j++) in[j] = b.zero;
    const Body kernel = transient_of(width), limit = limit_of(width);
    for (size_t from = 0; from < b.count; from += chunk) {
        const size_t to = std::min(b.count, from + chunk), whole = from + (to - from) / width * width;
        const uint64_t a = __rdtsc();
        for (size_t i = from; i < whole; i += width) limit(b.k, limited, b.point, i);
        if (whole < to) rest(limits, 9, 4, b.k, limited, b.point, whole, to - whole, width);
        const uint64_t c = __rdtsc();
        for (size_t i = from; i < whole; i += width) kernel(b.k, in, b.out, i);
        const uint64_t d = __rdtsc();
        if (whole < to) rest(transients, most_in, outs, b.k, in, b.out, whole, to - whole, width);
        const uint64_t e = __rdtsc();
        width == 8 ? carry<8>(b, from, to) : width == 4 ? carry<4>(b, from, to) : width == 2 ? carry<2>(b, from, to) : carry<1>(b, from, to);
        if (t) { t->limit += c - a; t->kernel += d - c; t->rest += e - d; t->carry += __rdtsc() - e; }
    }
}

enum Store { plain, ahead, past };
// One loop a block of eight: everything that is not an input or an output stays in registers and one small buffer.
// `tiles`: outputs of a block side by side (block, output, lane) instead of a column an output.
static void fused(const Batch& b, const double* v, bool tiles, Store store, double* tile) {
    alignas(64) double x[4][8], made[outs][8];
    const double* in[most_in] = {b.point[0], b.point[1], b.point[2], b.point[3], b.one};
    for (int j = 5; j < most_in; j++) in[j] = b.zero;
    double* made_at[outs];
    for (size_t i = 0; i < b.count; i += 8) {                // columns are whole vectors long: the last block repeats its last
        for (int k = 0; k < 4; k++) for (int l = 0; l < 8; l++) x[k][l] = v[b.entry[k][std::min(i + l, b.count - 1)]];
        const double* li[9];
        for (int j = 0; j < 4; j++) { li[j] = x[j]; li[4 + j] = b.point[j] + i; }
        li[8] = b.one + i;
        double* lo[4] = {b.point[0] + i, b.point[1] + i, b.point[2] + i, b.point[3] + i};
        limit_8(b.k, li, lo, 0);
        for (int o = 0; o < outs; o++) made_at[o] = store == past ? made[o] : tiles ? tile + (i * outs + 8 * o) : b.out[o] + i;
        if (store == ahead) for (int o = 0; o < outs; o++) __builtin_prefetch(tiles ? tile + ((i + 16) * outs + 8 * o) : b.out[o] + i + 16, 1);
        const double* at[most_in];
        for (int j = 0; j < 4; j++) at[j] = b.point[j] + i;
        for (int j = 4; j < most_in; j++) at[j] = in[j] + i;
        transient_8(b.k, at, made_at, 0);
        const Eight xs = *(Eight*)x[2] - *(Eight*)(b.point[2] + i);
        for (int g = 0; g < 5; g++) *(Eight*)made_at[g_row[g] == 0 ? 0 : 1] += *(Eight*)made_at[2 + g] * (*(Eight*)x[g_column[g]] - *(Eight*)(b.point[g_column[g]] + i) - xs);
        if (store == past) for (int o = 0; o < outs; o++) stream(tiles ? tile + (i * outs + 8 * o) : b.out[o] + i, made[o]);
    }
    if (store == past) _mm_sfence();
}

static void read_cards(const char* path) {
    std::FILE* f = std::fopen(path, "r");
    if (!f) { std::perror(path); std::exit(1); }
    char line[256], name[128];
    double value;
    int card = -1;
    double* words = nullptr;
    auto finish = [&] {
        if (card < 0) return;
        if (card_finish(words) || card_kernel(words) != 1) { std::fprintf(stderr, "card %d is not the folded kernel's\n", card); std::exit(1); }
        table_of[card] = card_table(words);
    };
    while (std::fgets(line, sizeof line, f)) {
        if (!std::strncmp(line, "card", 4)) { finish(); card++; words = make<double>(card_words()); card_init(words); continue; }
        if (std::sscanf(line, "%127s %lf", name, &value) == 2 && card_set(words, name, value)) { std::fprintf(stderr, "refused %s\n", name); std::exit(1); }
    }
    finish();
    std::fclose(f);
}

int main(int argc, char** argv) {
    if (argc < 5) return 2;
    read_cards(argv[1]);
    if (input_count != most_in || output_count != outs) { std::fprintf(stderr, "the kernel has %zu inputs, %zu outputs\n", input_count, output_count); return 1; }
    const std::string what = argv[2];
    const int rounds = std::atoi(argv[3]);
    const double tsc = [] { const double a = now_ns(); const uint64_t t = __rdtsc(); while (now_ns() - a < 2e7) {} return (__rdtsc() - t) / (now_ns() - a); }();
    std::printf("%s; %.3f ticks a ns; %zu constants, %zu inputs, %zu outputs\n", argv[1], tsc, constant_count, input_count, output_count);

    for (int a = 4; a < argc; a++) {
        const size_t n = std::atol(argv[a]);
        const int inner = std::max<size_t>(1, 400000 / n);  // some 40 ms a variant and round
        char title[200];
        if (what == "split") {
            Chain c(n, 0, Pages::small);
            for (int width : {8, 4, 2, 1}) {
                std::vector<double> part[7];
                for (int r = 0; r < rounds; r++) {
                    Ticks t;
                    const double before = now_ns();
                    for (int q = 0; q < inner; q++) { for (Batch& b : c.batch) as_core(b, (q & 1 ? c.v : c.w).data(), width, 424, &t); const uint64_t p = __rdtsc(); c.pull(0); t.pull += __rdtsc() - p; }
                    const double per = 1 / (tsc * inner * c.n);
                    const double values[7] = {t.gather * per, t.limit * per, t.kernel * per, t.rest * per, t.carry * per, t.pull * per, (now_ns() - before) / (inner * c.n)};
                    for (int j = 0; j < 7; j++) part[j].push_back(values[j]);
                }
                std::printf("SPLIT %zu transistors, width %d: gather %.1f limit %.1f kernel %.1f partial %.1f carry %.1f | pull %.1f | all %.1f ns a transistor\n", c.n, width,
                    median(part[0]), median(part[1]), median(part[2]), median(part[3]), median(part[4]), median(part[5]), median(part[6]));
            }
        } else if (what == "shape" || what == "memory") {
            const bool memory = what == "memory";
            Chain small(n, 0, Pages::small), off(n, 16, Pages::small), huge(n, 0, memory ? Pages::huge : Pages::small);
            Table all, stage;
            for (int r = 0; r < rounds; r++) {
                auto time = [&](const char* name, Chain& c, int form, auto job) {
                    double in_stage = 0;
                    const double t = now_ns();
                    for (int q = 0; q < inner; q++) { const uint64_t s = __rdtsc(); job(c, (q & 1 ? c.v : c.w).data()); in_stage += __rdtsc() - s; c.pull(form); }
                    all.add(name, (now_ns() - t) / (inner * c.n)); stage.add(name, in_stage / tsc / (inner * c.n));
                };
                auto core = [](size_t chunk) { return [chunk](Chain& c, const double* v) { for (Batch& b : c.batch) as_core(b, v, 8, chunk, nullptr); }; };
                auto one = [](bool tiles, Store store) { return [=](Chain& c, const double* v) { for (int k = 0; k < 2; k++) fused(c.batch[k], v, tiles, store, c.cells + k * outs * c.stride); }; };
                time("as the core, width 8", small, 0, core(424));
                if (!memory) {
                    time("as the core, 16 bytes past a line", off, 0, core(424));
                    time("as the core, chunks of 64", small, 0, core(64));
                    time("as the core, chunks of 8", small, 0, core(8));
                    time("one loop a block", small, 0, one(false, plain));
                    time("one loop a block, 16 bytes past a line", off, 0, one(false, plain));
                    time("one loop a block, tiles", small, 1, one(true, plain));
                } else {
                    time("as the core, huge pages", huge, 0, core(424));
                    time("one loop a block", small, 0, one(false, plain));
                    time("one loop, write prefetch", small, 0, one(false, ahead));
                    time("one loop, streaming", small, 0, one(false, past));
                    time("one loop, tiles", small, 1, one(true, plain));
                    time("one loop, huge pages", huge, 0, one(false, plain));
                    time("one loop, huge pages, write prefetch", huge, 0, one(false, ahead));
                    time("one loop, huge pages, streaming", huge, 0, one(false, past));
                    time("one loop, huge pages, tiles", huge, 1, one(true, plain));
                }
            }
            std::snprintf(title, sizeof title, "%s, %zu transistors, %.1f MB staged: stage and pull, ns a transistor", what.c_str(), small.n, small.cell_count * 8e-6);
            all.print(title);
            stage.print("  the stage alone");
            if (memory) std::printf("  huge pages given: %ld kB\n", huge_kilobytes());
        } else if (what == "mixed") {
            // A list of n awake transistors, n and p at random: a list a card, padded; or one list with two cards a vector.
            Random random;
            std::vector<double> x[4], out(outs * (n + 16)), one(n + 16, 1), zero(n + 16);
            std::vector<uint8_t> is_p(n);
            for (auto& column : x) column.resize(n + 16);
            for (size_t i = 0; i < n; i++) { is_p[i] = random() & 1; for (auto& column : x) column[i] = 1.2 * random.unit(); }
            std::vector<uint32_t> of[2];
            for (size_t i = 0; i < n; i++) of[is_p[i]].push_back(i);
            alignas(64) static double lanes[300][8];
            Table t;
            const double* k0 = table_of[0]; const double* k1 = table_of[1];
            for (int r = 0; r < rounds; r++) {
                alignas(64) double held[4][8], made[outs][8];
                double* to[outs]; for (int o = 0; o < outs; o++) to[o] = made[o];
                const double* in[most_in] = {held[0], held[1], held[2], held[3], one.data()};
                for (int j = 5; j < most_in; j++) in[j] = zero.data();
                double s = now_ns();
                for (int q = 0; q < inner; q++) for (int card = 0; card < 2; card++) { const auto& list = of[card]; for (size_t i = 0; i < list.size(); i += 8) {
                    const size_t here = std::min<size_t>(8, list.size() - i);
                    for (int l = 0; l < 8; l++) { const uint32_t d = list[i + std::min<size_t>(l, here - 1)]; for (int j = 0; j < 4; j++) held[j][l] = x[j][d]; }
                    transient_8(table_of[card], in, to, 0);
                    for (int o = 0; o < outs; o++) for (size_t l = 0; l < here; l++) out[o * n + list[i + l]] = made[o][l];
                } }
                t.add("a list a card", (now_ns() - s) / (inner * n));
                s = now_ns();
                for (int q = 0; q < inner; q++) for (size_t i = 0; i < n; i += 8) {
                    const size_t here = std::min<size_t>(8, n - i);
                    uint8_t who = 0;
                    for (int l = 0; l < 8; l++) { const size_t d = i + std::min<size_t>(l, here - 1); who |= is_p[d] << l; for (int j = 0; j < 4; j++) held[j][l] = x[j][d]; }
                    two_8(k0, k1, who, in, to, 0);
                    for (int o = 0; o < outs; o++) for (size_t l = 0; l < here; l++) out[o * n + i + l] = made[o][l];
                }
                t.add("one list, two cards blended", (now_ns() - s) / (inner * n));
                s = now_ns();
                for (int q = 0; q < inner; q++) for (size_t i = 0; i < n; i += 8) {
                    const size_t here = std::min<size_t>(8, n - i);
                    for (int l = 0; l < 8; l++) { const size_t d = i + std::min<size_t>(l, here - 1); const double* k = table_of[is_p[d]]; for (size_t c = 0; c < constant_count; c++) lanes[c][l] = k[c]; for (int j = 0; j < 4; j++) held[j][l] = x[j][d]; }
                    lane_8(lanes[0], in, to, 0);
                    for (int o = 0; o < outs; o++) for (size_t l = 0; l < here; l++) out[o * n + i + l] = made[o][l];
                }
                t.add("one list, a table a lane, filled a vector", (now_ns() - s) / (inner * n));
                s = now_ns();
                for (int q = 0; q < inner; q++) for (size_t i = 0; i < n; i += 8) {
                    const size_t here = std::min<size_t>(8, n - i);
                    for (int l = 0; l < 8; l++) { const size_t d = i + std::min<size_t>(l, here - 1); for (int j = 0; j < 4; j++) held[j][l] = x[j][d]; }
                    lane_8(lanes[0], in, to, 0);
                    for (int o = 0; o < outs; o++) for (size_t l = 0; l < here; l++) out[o * n + i + l] = made[o][l];
                }
                t.add("one list, a table a lane, kept", (now_ns() - s) / (inner * n));
            }
            std::snprintf(title, sizeof title, "mixed, a list of %zu (%zu n, %zu p), ns a transistor", n, of[0].size(), of[1].size());
            t.print(title);
        } else if (what == "volts") {
            for (double volts : {1.2, 4., 12., 40., 200., 1000.}) {
                Chain c(n, 0, Pages::small, volts);
                Table t;
                std::vector<double> bits[2];
                const unsigned mode = _mm_getcsr();
                for (int r = 0; r < rounds; r++) for (int flush = 0; flush < 2; flush++) {
                    _mm_setcsr(flush ? mode | 0x8040 : mode);
                    const double s = now_ns();
                    for (int q = 0; q < inner; q++) for (Batch& b : c.batch) {
                        const double* in[most_in] = {b.point[0], b.point[1], b.point[2], b.point[3], b.one};
                        for (int j = 5; j < most_in; j++) in[j] = b.zero;
                        for (size_t i = 0; i < b.count; i += 8) transient_8(b.k, in, b.out, i);
                    }
                    _mm_setcsr(mode);
                    t.add(flush ? "subnormals flushed" : "as built", (now_ns() - s) / (inner * c.n));
                    bits[flush].assign(c.cells, c.cells + c.cell_count);
                }
                size_t moved = 0; double most = 0;
                for (size_t j = 0; j < bits[0].size(); j++) if (std::memcmp(&bits[0][j], &bits[1][j], 8)) { moved++; most = std::max(most, std::fabs(bits[0][j] - bits[1][j])); }
                std::snprintf(title, sizeof title, "volts, %g V, %zu transistors: %zu of %zu outputs move by flushing, the most by %.2g", volts, n, moved, bits[0].size(), most);
                t.print(title);
            }
        } else return 2;
    }
}
