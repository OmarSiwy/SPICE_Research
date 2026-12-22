// The two sweeps of the thinned L, by how rows of like shape are taken sixteen at a time. One core; least and median of many.
//
//   sweeps <dump> [order file]
//
// `few`: under so many rows left of a level they run alone, else the slice is filled up with empty rows. (The slices of sliced.hpp
// filled up the same way took 17.1 and 19.7 us for few = 8 and 4, against 16.6 without: logic_10k, 22 Dec.)
// `level order`: the vector itself is laid out level by level, so that the rows of a slice stand side by side and are loaded and
// stored whole; the way up takes the same levels backwards.
#include "common.hpp"
#include "../../testbed/engine/sliced.hpp"
#include <chrono>

static double now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

#ifdef __AVX512F__
struct InLevels {
    struct Slice { int first, rows, length, at; };
    struct Side { std::vector<Slice> slices; Ints other; std::vector<float> value; } down, up;
    Ints place, back;                   // step -> place, and back
    std::vector<float> inverse;
    int n = 0;
    void side(Side& s, const std::vector<int>& ends, const Ints& start, const Ints& index, const std::vector<float>& values, int least) {
        for (size_t l = 0, k = 0; l < ends.size(); l++) for (; (int)k < ends[l];) {
            const int left = ends[l] - k, rows = left >= least ? std::min(left, 16) : 1;
            int longest = 0;
            for (int c = 0; c < rows; c++) longest = std::max(longest, start[back[k + c] + 1] - start[back[k + c]]);
            s.slices.push_back({(int)k, rows, longest, (int)s.other.size()});
            const int wide = rows == 1 ? 1 : 16;
            const size_t at = s.other.size();
            s.other.resize(at + (size_t)wide * longest, n); s.value.resize(s.other.size(), 0);
            for (int c = 0; c < rows; c++) { const int i = back[k + c]; for (int p = start[i], e = 0; p < start[i + 1]; p++, e++) { s.other[at + e * wide + c] = place[index[p]]; s.value[at + e * wide + c] = values[p]; } }
            k += rows;
        }
    }
    void build(const SparseFactor& l, int least) {
        n = l.n;
        Ints by_row(n + 1, 0), index(l.row.size()), level(n, 0);
        std::vector<float> values(l.row.size());
        for (int r : l.row) by_row[r + 1]++;
        for (int r = 0; r < n; r++) by_row[r + 1] += by_row[r];
        Ints next(by_row.begin(), by_row.end() - 1);
        for (int j = 0; j < n; j++) for (int p = l.start[j]; p < l.start[j + 1]; p++) { const int q = next[l.row[p]]++; index[q] = j; values[q] = l.value[p]; }
        int levels = 0;
        for (int i = 0; i < n; i++) { for (int p = by_row[i]; p < by_row[i + 1]; p++) level[i] = std::max(level[i], level[index[p]] + 1); levels = std::max(levels, level[i] + 1); }
        back.resize(n); place.resize(n); inverse.resize(n + 1, 0);
        std::iota(back.begin(), back.end(), 0);
        auto length = [&](int i) { return 64 * (by_row[i + 1] - by_row[i]) + std::min(63, l.start[i + 1] - l.start[i]); };
        std::stable_sort(back.begin(), back.end(), [&](int a, int b) { return level[a] != level[b] ? level[a] < level[b] : length(a) > length(b); });
        for (int k = 0; k < n; k++) { place[back[k]] = k; inverse[k] = l.inverse[back[k]]; }
        std::vector<int> ends(levels, 0);
        for (int k = 0; k < n; k++) ends[level[back[k]]] = k + 1;
        side(down, ends, by_row, index, values, least);
        side(up, ends, l.start, l.row, l.value, least);
        std::reverse(up.slices.begin(), up.slices.end());
    }
    static void run(const Side& s, float* w) {
        for (const Slice& q : s.slices) {
            const float* v = &s.value[q.at];
            const int* o = &s.other[q.at];
            if (q.length == 0) continue;
            if (q.rows == 1) { float t = w[q.first]; for (int e = 0; e < q.length; e++) t -= v[e] * w[o[e]]; w[q.first] = t; continue; }
            const __mmask16 m = __mmask16((1u << q.rows) - 1);
            __m512 t = _mm512_maskz_loadu_ps(m, w + q.first);
            for (int e = 0; e < q.length; e++, v += 16, o += 16) t = _mm512_fnmadd_ps(_mm512_loadu_ps(v), _mm512_i32gather_ps(_mm512_loadu_si512(o), w, 4), t);
            _mm512_mask_storeu_ps(w + q.first, m, t);
        }
    }
    void solve(const float* in, float* out, float* w) const {
        for (int k = 0; k < n; k++) w[k] = in[back[k]];
        w[n] = 0;
        run(down, w);
        for (int k = 0; k < n; k++) w[k] *= inverse[k];
        run(up, w);
        for (int k = 0; k < n; k++) out[back[k]] = w[k];
    }
};
#endif

template <class F> void clock_it(const char* name, F&& f) {
    std::vector<double> t;
    for (int k = 0; k < 3000; k++) { const double a = now(); f(); t.push_back(1e6 * (now() - a)); }
    std::sort(t.begin(), t.end());
    std::printf("  %-28s least %6.1f us, median %6.1f\n", name, t[0], t[t.size() / 2]);
}

int main(int argc, char** argv) {
    if (argc < 2) stop("sweeps <dump> [order file]");
    const Sequence q = read_sequence(argv[1]);
    const Ints order = order_for(q.rows, argc > 2 ? argv[2] : "");
    SparseFactor l;
    if (!l.factor(q.rows, q.values[0].data(), order, 1e-3)) stop("not positive");
    const int n = l.n;
    std::vector<float> in(n + 1, 0), w(n + 1, 0), out(n + 1, 0), first(n);
    for (int i = 0; i < n; i++) in[i] = float(q.right[0][order[i]]);
    std::printf("%s: %d unknowns, %zu entries of L, %d levels\n", argv[1], n, l.row.size(), l.levels());
    auto plain = [&](float* v) {
        for (int j = 0; j < n; j++) { const float x = v[j]; for (int p = l.start[j]; p < l.start[j + 1]; p++) v[l.row[p]] -= l.value[p] * x; v[j] = x * l.inverse[j]; }
        for (int j = n - 1; j >= 0; j--) { float x = v[j]; for (int p = l.start[j]; p < l.start[j + 1]; p++) x -= l.value[p] * v[l.row[p]]; v[j] = x; }
    };
    clock_it("by columns", [&] { std::copy(in.begin(), in.end(), out.begin()); plain(out.data()); });
    std::copy(out.begin(), out.begin() + n, first.begin());
    auto apart = [&] { double off = 0, size = 0; for (int i = 0; i < n; i++) { off = std::max(off, (double)std::fabs(out[i] - first[i])); size = std::max(size, (double)std::fabs(first[i])); } std::printf("      apart %.1e\n", off / size); };
    Sliced slices;
    slices.build({0, n, n}, l.start, l.row, l.value, l.inverse);
    clock_it("slices", [&] { std::copy(in.begin(), in.end(), out.begin()); slices.down[0].run(out.data()); for (int i = 0; i < n; i++) out[i] *= slices.inverse[i]; slices.up[0].run(out.data()); });
    apart();
#ifdef __AVX512F__
    for (int few : {16, 8, 4, 2}) {
        InLevels s;
        s.build(l, few);
        clock_it(("level order, few " + std::to_string(few)).c_str(), [&] { s.solve(in.data(), out.data(), w.data()); });
        apart();
    }
#endif
}
