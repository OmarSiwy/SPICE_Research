// The two sweeps of a thinned L D L' in slices of sixteen, eight or four rows: rows of one level of the elimination, sorted by length,
// so that they take their entries side by side. A row with no fellows in its level runs alone, and so does a long one, whose
// own entries fill a vector.
#pragma once
#include "sparse_factor.hpp"
#include <algorithm>
#include <numeric>
#include <immintrin.h>

// sum -= v * w[o] (or +=) for sixteen lanes, the loads as gathers: sixteen scalar ones into memory and one wide load back
// would wait for each other.
#ifdef __AVX512F__
struct Sixteen {
    __m512 v;
    static Sixteen zero() { return {_mm512_setzero_ps()}; }
    static Sixteen gather(const float* w, const int* o) { return {_mm512_i32gather_ps(_mm512_loadu_si512(o), w, 4)}; }
    void less(const float* a, const Sixteen& b) { v = _mm512_fnmadd_ps(_mm512_loadu_ps(a), b.v, v); }
    void more(const float* a, const Sixteen& b) { v = _mm512_fmadd_ps(_mm512_loadu_ps(a), b.v, v); }
    void store(float* out) const { _mm512_storeu_ps(out, v); }
};
#else
struct Sixteen {
    __m256 v[2];
    static Sixteen zero() { return {{_mm256_setzero_ps(), _mm256_setzero_ps()}}; }
    static __m256 eight(const float* w, const int* o) { return _mm256_i32gather_ps(w, _mm256_loadu_si256((const __m256i*)o), 4); }
    static Sixteen gather(const float* w, const int* o) { return {{eight(w, o), eight(w, o + 8)}}; }
    void less(const float* a, const Sixteen& b) { for (int k = 0; k < 2; k++) v[k] = _mm256_fnmadd_ps(_mm256_loadu_ps(a + 8 * k), b.v[k], v[k]); }
    void more(const float* a, const Sixteen& b) { for (int k = 0; k < 2; k++) v[k] = _mm256_fmadd_ps(_mm256_loadu_ps(a + 8 * k), b.v[k], v[k]); }
    void store(float* out) const { _mm256_storeu_ps(out, v[0]); _mm256_storeu_ps(out + 8, v[1]); }
};
#endif

// The same for eight and for four rows, and one long row's own sum over eight entries at a time.
struct Eights {
    __m256 v;
    static Eights gather(const float* w, const int* o) { return {_mm256_i32gather_ps(w, _mm256_loadu_si256((const __m256i*)o), 4)}; }
    void less(const float* a, const Eights& b) { v = _mm256_fnmadd_ps(_mm256_loadu_ps(a), b.v, v); }
    void store(float* out) const { _mm256_storeu_ps(out, v); }
};
struct Fours {
    __m128 v;
    static Fours gather(const float* w, const int* o) { return {_mm_set_ps(w[o[3]], w[o[2]], w[o[1]], w[o[0]])}; }
    void less(const float* a, const Fours& b) { v = _mm_fnmadd_ps(_mm_loadu_ps(a), b.v, v); }
    void store(float* out) const { _mm_storeu_ps(out, v); }
};

struct Sliced {
    static const int S = 16, long_row = 16;
    struct Slice { int first, rows, length, at; };      // its rows in `row`, its entries in `value` (length x rows)
    struct Side {
        std::vector<Slice> slices;
        Ints row, from, other;                  // where a row goes and where it starts from; what it reads
        std::vector<float> value;
        int levels = 0;
        // Row k: w[to[k]] = w[of[k]] - the sum of values[p] w[index[p]] for p from start[k] to start[k + 1]; every row after those that
        // make what it reads. What nobody here makes is ready before they begin. Rows that wait for each other are on
        // different levels. The rows left of a level, under sixteen, run alone or by eight and four: filling a slice up with
        // rows of zeros is slower, and so is a vector laid out level by level (campaign/matrix/sweeps.cpp). Everything is counted first
        // and written once: this is done for every factor. A row's sum does not depend on the slice it is in: the same order, the same
        // fused steps; a row of `long_row` entries and more is always summed alone. w has `places` places; `zero` holds zero.
        void build(int places, int zero, const Ints& to, const Ints& of, const int* start, const int* index, const float* values) {
            static thread_local Ints level, order, first, by_length, count;
            const int m = to.size();
            if ((int)level.size() < places) level.assign(places, -1);       // -1 between two calls
            levels = 0;
            int longest = 0;
            for (int k = 0; k < m; k++) {
                int above = of[k] == to[k] ? -1 : level[of[k]];
                for (int p = start[k]; p < start[k + 1]; p++) above = std::max(above, level[index[p]]);      // what is not made here stays at -1
                level[to[k]] = above + 1;
                levels = std::max(levels, above + 2);
                longest = std::max(longest, start[k + 1] - start[k]);
            }
            // By level, in a level by length, the longest first: two passes of counting, each keeping the order before it.
            count.assign(longest + 2, 0);
            for (int k = 0; k < m; k++) count[longest - (start[k + 1] - start[k]) + 1]++;
            for (int k = 0; k <= longest; k++) count[k + 1] += count[k];
            by_length.resize(m); order.resize(m);
            for (int k = 0; k < m; k++) by_length[count[longest - (start[k + 1] - start[k])]++] = k;
            first.assign(levels + 1, 0);
            for (int k = 0; k < m; k++) first[level[to[k]] + 1]++;
            for (int k = 0; k < levels; k++) first[k + 1] += first[k];
            for (int k : by_length) order[first[level[to[k]]]++] = k;         // first[l]: the end of level l from here on
            slices.clear();
            size_t rows_all = 0, room = 0;
            for (int k = 0, l = 0; k < m;) {
                while (first[l] <= k) l++;
                const int length = start[order[k] + 1] - start[order[k]], left = first[l] - k, here = length >= long_row ? 1 : left >= 16 ? 16 : left >= 8 ? 8 : left >= 4 ? 4 : 1;
                slices.push_back({(int)rows_all, here, length, (int)room});
                rows_all += here; room += (size_t)here * length;
                k += here;
            }
            row.resize(rows_all); from.resize(rows_all); other.assign(room, zero); value.assign(room, 0);
            for (const Slice& s : slices) for (int c = 0; c < s.rows; c++) {
                const int k = order[s.first + c], begin = start[k], length = start[k + 1] - begin;
                row[s.first + c] = to[k]; from[s.first + c] = of[k];
                int* o = other.data() + s.at + c;
                float* v = value.data() + s.at + c;
                for (int e = 0; e < length; e++) { o[e * s.rows] = index[begin + e]; v[e * s.rows] = values[begin + e]; }
            }
            for (int r : to) level[r] = -1;
        }
        void run_one(double* w) const {                     // the same in f64, row by row
            for (const Slice& s : slices) for (int l = 0; l < s.rows; l++) { double sum = w[from[s.first + l]]; for (int e = 0; e < s.length; e++) sum -= value[s.at + e * s.rows + l] * w[other[s.at + e * s.rows + l]]; w[row[s.first + l]] = sum; }
        }
        template <class Lanes> static void take(const float* v, const int* o, const int* f, const int* r, int length, int lanes, float* w) {
            Lanes all = Lanes::gather(w, f);
            for (int e = 0; e < length; e++, v += lanes, o += lanes) all.less(v, Lanes::gather(w, o));
            float sum[S];
            all.store(sum);
            for (int l = 0; l < lanes; l++) w[r[l]] = sum[l];
        }
        void run(float* w) const {
            for (const Slice& s : slices) {
                const float* v = value.data() + s.at;
                const int *o = other.data() + s.at, *r = &row[s.first], *f = &from[s.first];
                if (s.length == 0) { for (int l = 0; l < s.rows; l++) w[r[l]] = w[f[l]]; continue; }
                if (s.rows == 16) take<Sixteen>(v, o, f, r, s.length, 16, w);
                else if (s.rows == 8) take<Eights>(v, o, f, r, s.length, 8, w);
                else if (s.rows == 4) take<Fours>(v, o, f, r, s.length, 4, w);
                else {
                    float sum = w[f[0]];
                    int e = 0;
                    if (s.length >= long_row) {
                        __m256 part = _mm256_setzero_ps();
                        for (; e + 8 <= s.length; e += 8) part = _mm256_fmadd_ps(_mm256_loadu_ps(v + e), Eights::gather(w, o + e).v, part);
                        float each[8];
                        _mm256_storeu_ps(each, part);
                        sum -= ((each[0] + each[4]) + (each[1] + each[5])) + ((each[2] + each[6]) + (each[3] + each[7]));
                    }
                    for (; e < s.length; e++) sum = __builtin_fmaf(-v[e], w[o[e]], sum);
                    w[r[0]] = sum;
                }
            }
        }
    };
    int n = 0;
    std::vector<Side> down, up;                 // a set of rows each
    std::vector<float> inverse;

    // From L by columns below the diagonal; parts are [from[k], from[k + 1]), the last one the top.
    void build(const Ints& from, const Ints& start, const Ints& row, const std::vector<float>& value, const std::vector<float>& inverse_) {
        n = inverse_.size();
        inverse = inverse_;
        Ints by_row(n + 1, 0), index(row.size());
        std::vector<float> values(row.size());
        for (int r : row) by_row[r + 1]++;
        for (int r = 0; r < n; r++) by_row[r + 1] += by_row[r];
        Ints next(by_row.begin(), by_row.end() - 1);
        for (int j = 0; j < n; j++) for (int p = start[j]; p < start[j + 1]; p++) { const int q = next[row[p]]++; index[q] = j; values[q] = value[p]; }
        const int parts = from.size() - 1;
        down.assign(parts, {}); up.assign(parts, {});
        for (int k = 0; k < parts; k++) {
            const int m = from[k + 1] - from[k];
            Ints rows(m), back(m), begin{0}, ends;
            std::vector<float> of;
            std::iota(rows.begin(), rows.end(), from[k]);
            down[k].build(n + 1, n, rows, rows, by_row.data() + from[k], index.data(), values.data());
            for (int q = 0; q < m; q++) { const int j = back[q] = from[k + 1] - 1 - q; ends.insert(ends.end(), row.begin() + start[j], row.begin() + start[j + 1]); of.insert(of.end(), value.begin() + start[j], value.begin() + start[j + 1]); begin.push_back(ends.size()); }
            up[k].build(n + 1, n, back, back, begin.data(), ends.data(), of.data());
        }
    }
};

// Some rows of a sparse matrix in slices of sixteen, sorted by length within windows of 64, for y = A x in f32.
struct SlicedMatrix {
    static const int S = 16, window = 64;
    int n = 0, rows_here = 0;
    Ints row, start, length, other, from;       // from: place -> entry of the caller's values
    std::vector<float> value;
    // `nothing`: a place among the caller's values that holds zero.
    void build(const Rows& rows, const Ints& which, int nothing) {
        n = rows.n;
        row = which;
        const int m = rows_here = row.size();
        for (int w = 0; w < m; w += window) std::stable_sort(row.begin() + w, row.begin() + std::min(m, w + window), [&](int a, int b) { return rows.start[a + 1] - rows.start[a] > rows.start[b + 1] - rows.start[b]; });
        while (row.size() % S) row.push_back(n);
        for (size_t k = 0; k < row.size(); k += S) {
            int longest = 0;
            for (int l = 0; l < S; l++) if (row[k + l] < n) longest = std::max(longest, rows.start[row[k + l] + 1] - rows.start[row[k + l]]);
            start.push_back(other.size());
            length.push_back(longest);
            for (int e = 0; e < longest; e++) for (int l = 0; l < S; l++) {
                const int r = row[k + l], p = r < n ? rows.start[r] + e : 0;
                const bool there = r < n && p < rows.start[r + 1];
                other.push_back(there ? rows.column[p] : n);
                from.push_back(there ? p : nothing);
            }
        }
        value.assign(other.size(), 0);
    }
    void fill(const double* values) {
        const int* at = from.data();
        float* to = value.data();
        for (size_t k = 0, end = other.size(); k < end; k++) to[k] = float(values[at[k]]);
    }
    // x and y have n + 1 places; x[n] is zero. y = scale (A x).
    void multiply(const float* x, const float* scale, float* y) const {
        const int whole = rows_here / S, all_ = start.size();
        const auto product = [&](int s, float* sum) {
            const float* v = &value[start[s]];
            const int* o = &other[start[s]];
            Sixteen all = Sixteen::zero();
            for (int e = 0; e < length[s]; e++, v += S, o += S) all.more(v, Sixteen::gather(x, o));
            all.store(sum);
        };
        float sum[S];
        for (int s = 0; s < whole; s++) { product(s, sum); const int* r = &row[s * S]; for (int l = 0; l < S; l++) y[r[l]] = sum[l] * scale[r[l]]; }
        // The rows that fill the last slice up are nobody's.
        if (whole < all_) { product(whole, sum); const int* r = &row[whole * S]; for (int l = 0; l < rows_here - whole * S; l++) y[r[l]] = sum[l] * scale[r[l]]; }
    }
};
