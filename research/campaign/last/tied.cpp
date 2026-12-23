// cm-tied: a kernel for a transistor whose bulk is its source, timed beside the kernel as it is.
//   tied <cards.txt> <rounds>
// 64 transistors of a card in cache, n and p, vb = vs, drain and gate over 0 to 1.2 V; `forward` also with Vds in the card's
// usual sense. First how far the eleven outputs it keeps move, relative to the largest of their kind.
#include "../machine/common.hpp"
#include <cmath>
typedef const double* const* In;
typedef double* const* Out;
extern "C" {
size_t card_words(); void card_init(double*); int card_set(double*, const char*, double); int card_finish(double*); int card_kernel(double*); const double* card_table(const double*);
void transient_8(const double*, In, Out, size_t); void tied_8(const double*, In, Out, size_t); void forward_8(const double*, In, Out, size_t);
void tied_fill(double*); void forward_fill(double*);
extern const size_t plain_count, tied_words, forward_words;
}
const int outs = 19, wanted[] = {0, 1, 2, 3, 7, 8, 9, 10, 11, 13, 14}, kind[] = {0, 0, 1, 1, 2, 2, 2, 3, 3, 3, 3};
int main(int argc, char** argv) {
    if (argc < 3) return 2;
    std::vector<double> table[2][3];
    std::FILE* f = std::fopen(argv[1], "r");
    char line[256], name[128];
    double value, *words = nullptr;
    int card = -1;
    auto finish = [&] {
        if (card < 0) return;
        if (card_finish(words) || card_kernel(words) != 1) { std::puts("a card is not the kernel's"); std::exit(1); }
        const double* plain = card_table(words);
        table[card][0].assign(plain, plain + plain_count);
        for (int k = 1; k < 3; k++) { table[card][k] = table[card][0]; table[card][k].resize(k == 1 ? tied_words : forward_words); (k == 1 ? tied_fill : forward_fill)(table[card][k].data()); }
    };
    while (f && std::fgets(line, sizeof line, f)) {
        if (!std::strncmp(line, "card", 4)) { finish(); card++; words = make<double>(card_words()); card_init(words); }
        else if (std::sscanf(line, "%127s %lf", name, &value) == 2) card_set(words, name, value);
    }
    finish();
    const int many = 4096, n = 64;
    double *x[2] = {make<double>(4 * many), make<double>(4 * many)}, *one = make<double>(many), *zero = make<double>(many), *made[3];
    for (auto& m : made) m = make<double>(outs * many);
    for (int i = 0; i < many; i++) one[i] = 1;
    Random random;
    for (int c = 0; c < 2; c++) for (int i = 0; i < many; i++) {
        const double rail = c ? 1.2 : 0, away = 1.2 * random.unit();
        x[c][i] = c ? rail - away : away;                                      // drain: Vds in the card's usual sense
        x[c][many + i] = 1.2 * random.unit();
        x[c][2 * many + i] = x[c][3 * many + i] = rail;
    }
    void (*body[3])(const double*, In, Out, size_t) = {transient_8, tied_8, forward_8};
    const double* in[16];
    double* out[outs];
    auto at = [&](int c, int k) { for (int t = 0; t < 4; t++) in[t] = x[c] + t * many; in[4] = one; for (int j = 5; j < 16; j++) in[j] = zero; for (int o = 0; o < outs; o++) out[o] = made[k] + o * many; };
    for (int k = 1; k < 3; k++) {
        double worst = 0; long bad = 0;
        for (int c = 0; c < 2; c++) {
            for (int j : {0, k}) { at(c, j); for (int i = 0; i < many; i += 8) body[j](table[c][j].data(), in, out, i); }
            double scale[4] = {};
            for (int o = 0; o < 11; o++) for (int i = 0; i < many; i++) scale[kind[o]] = std::max(scale[kind[o]], std::fabs(made[0][wanted[o] * many + i]));
            for (int o = 0; o < 11; o++) for (int i = 0; i < many; i++) { const double d = made[k][wanted[o] * many + i] - made[0][wanted[o] * many + i]; bad += !std::isfinite(d); if (std::isfinite(d)) worst = std::max(worst, std::fabs(d) / scale[kind[o]]); }
        }
        std::printf("APART %s: worst %.1e of the largest of its kind, %ld not finite\n", k == 1 ? "tied" : "forward", worst, bad);
    }
    Table t;
    for (int r = 0; r < std::atoi(argv[2]); r++) for (int k = 0; k < 3; k++) {
        const double s = now_ns();
        for (int q = 0; q < 400; q++) for (int c = 0; c < 2; c++) { at(c, k); for (int i = 0; i < n; i += 8) body[k](table[c][k].data(), in, out, i); }
        t.add(k == 0 ? "the kernel as it is" : k == 1 ? "bulk tied to source" : "tied, and Vds in the usual sense", (now_ns() - s) / (800. * n));
    }
    t.print("ns a transistor, eight at a time, one core");
}
