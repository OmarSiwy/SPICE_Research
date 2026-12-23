// The kernel alone, against rewritings of it that divide less (divide.py): ns a transistor, and how far the outputs move.
//   kernel_loop <cards.txt> <rounds>
// Time: 64 transistors of a card in cache, n and p, bias points over all regions, the variants in turn.
// Subnormals: all four terminals at random up to 1.2, 4, 40 and 1,000 V, against a transistor whose source and bulk are at
//        a rail, with the processor's subnormals as they are and flushed; and how many outputs flushing moves.
// Distance: 40,000 random points at each of four voltage ranges, against the kernel at width 1; relative to the largest
// partial (or current, or charge) of the same row, so that a small entry beside a large one is not judged by itself.
#include "common.hpp"
#include <cmath>
typedef const double* const* In;
typedef double* const* Out;
typedef void (*Body)(const double*, In, Out, size_t);
extern "C" {
size_t card_words(); void card_init(double*); int card_set(double*, const char*, double); int card_finish(double*); int card_kernel(double*); const double* card_table(const double*);
#define BODY(name) void name##_4(const double*, In, Out, size_t); void name##_8(const double*, In, Out, size_t);
BODY(transient) BODY(shared2) BODY(shared3) BODY(shared4) BODY(shared8) BODY(seed)
void transient_1(const double*, In, Out, size_t);
}
const int outs = 19, group[outs] = {0, 1, 2, 2, 2, 3, 3, 4, 4, 4, 5, 5, 5, 6, 6, 6, 7, 7, 7};
int main(int argc, char** argv) {
    if (argc < 3) return 2;
    const double* table[2] = {};
    { std::FILE* f = std::fopen(argv[1], "r"); char line[256], name[128]; double value; int card = -1; double* words = nullptr;
      auto finish = [&] { if (card >= 0) { if (card_finish(words) || card_kernel(words) != 1) { std::puts("a card is not the kernel's"); std::exit(1); } table[card] = card_table(words); } };
      while (f && std::fgets(line, sizeof line, f)) { if (!std::strncmp(line, "card", 4)) { finish(); card++; words = make<double>(card_words()); card_init(words); } else if (std::sscanf(line, "%127s %lf", name, &value) == 2) card_set(words, name, value); }
      finish(); }
    struct { const char* name; Body body[2]; } way[] = {{"the kernel", {transient_4, transient_8}}, {"pairs", {shared2_4, shared2_8}}, {"up to 3", {shared3_4, shared3_8}}, {"up to 4", {shared4_4, shared4_8}}, {"up to 8", {shared8_4, shared8_8}}, {"estimates (width 8)", {seed_4, seed_8}}};
    const int n = 64, many = 40000;
    double *x = make<double>(4 * many), *one = make<double>(many), *zero = make<double>(many), *made = make<double>(outs * many), *want = make<double>(outs * many);
    for (int i = 0; i < many; i++) one[i] = 1;
    Random random;
    auto columns = [&](int count, double* to, const double** in, double** out) { for (int t = 0; t < 4; t++) in[t] = x + t * many; in[4] = one; for (int j = 5; j < 16; j++) in[j] = zero; for (int o = 0; o < outs; o++) out[o] = to + o * (size_t)count; };
    const double* in[16]; double* out[outs];
    for (double volts : {1.5, 4., 12., 40.}) {
        for (int i = 0; i < 4 * many; i++) x[i] = volts * (random.unit() * 2 - 1) * (random() % 4 ? 1 : 1e-6);
        for (int k = 1; k < 6; k++) {
            double worst = 0; long lost = 0, same = 0;
            for (int card = 0; card < 2; card++) {
                columns(many, want, in, out); for (int i = 0; i < many; i++) transient_1(table[card], in, out, i);
                columns(many, made, in, out); for (int i = 0; i < many; i += 8) way[k].body[1](table[card], in, out, i);
                for (int i = 0; i < many; i++) {
                    double scale[8] = {};
                    for (int o = 0; o < outs; o++) scale[group[o]] = std::max(scale[group[o]], std::fabs(want[o * (size_t)many + i]));
                    for (int o = 0; o < outs; o++) {
                        const double a = made[o * (size_t)many + i], b = want[o * (size_t)many + i];
                        lost += std::isfinite(b) && !std::isfinite(a); same += a == b;
                        if (std::isfinite(a) && std::isfinite(b)) worst = std::max(worst, std::fabs(a - b) / (scale[group[o]] + (group[o] < 2 ? 1e-15 : group[o] < 4 ? 1e-13 : group[o] == 4 ? 1e-22 : 1e-21)));
                    }
                }
            }
            std::printf("APART %4.1f V, %-20s worst %.1e of the row's scale, %ld not finite, %.0f%% of the bits as they were\n", volts, way[k].name, worst, lost, 100. * same / (2. * outs * many));
        }
    }
    for (int i = 0; i < 4 * many; i++) x[i] = 1.2 * random.unit();
    for (int width : {8, 4}) {
        Table t;
        columns(many, made, in, out);
        for (int r = 0; r < std::atoi(argv[2]); r++) for (auto& w : way) {
            const double s = now_ns();
            for (int q = 0; q < 400; q++) for (int card = 0; card < 2; card++) for (int i = 0; i < n; i += width) w.body[width == 8](table[card], in, out, i);
            t.add(w.name, (now_ns() - s) / (400. * 2 * n));
        }
        char title[80]; std::snprintf(title, sizeof title, "KERNEL at width %d, ns a transistor", width); t.print(title);
    }
    for (double volts : {0., 1.2, 4., 40., 1000.}) {       // 0: source and bulk at a rail, the rest within 1.2 V
        for (int i = 0; i < many; i++) for (int t = 0; t < 4; t++) x[t * many + i] = volts == 0 ? (t > 1 ? 0 : 1.2 * random.unit()) : volts * (random.unit() * 2 - 1);
        Table t;
        const unsigned mode = _mm_getcsr();
        for (int r = 0; r < std::atoi(argv[2]); r++) for (int flush = 0; flush < 2; flush++) {
            columns(many, flush ? made : want, in, out);
            _mm_setcsr(flush ? mode | 0x8040 : mode);
            const double s = now_ns();
            for (int i = 0; i < 4000; i += 8) transient_8(table[0], in, out, i);
            const double ns = (now_ns() - s) / 4000;
            _mm_setcsr(mode);
            t.add(flush ? "subnormals flushed" : "as built", ns);
        }
        long moved = 0; double most = 0;
        for (int o = 0; o < outs; o++) for (int i = 0; i < 4000; i++) { const double a = made[o * (size_t)many + i], b = want[o * (size_t)many + i]; if (std::memcmp(&a, &b, 8)) { moved++; most = std::max(most, std::fabs(a - b)); } }
        char title[120]; std::snprintf(title, sizeof title, "SUBNORMALS %g V: flushing moves %ld of 76000 outputs, by at most %.1e", volts, moved, most); t.print(title);
    }
}
