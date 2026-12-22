// The two sweeps of a thinned L D L' in slices of sixteen rows: rows of one level of the elimination, sorted by length, so that
// sixteen of them take their entries side by side. A row with no fifteen fellows in its level runs alone.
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

struct Sliced {
    static const int S = 16;
    struct Slice { int first, rows, length, at; };      // its rows in `row`, its entries in `value` (length x rows)
    struct Side {
        std::vector<Slice> slices;
        Ints row, other;
        std::vector<float> value;
        int levels = 0;
        // Rows lo to hi of the lists; what they read outside lo to hi is ready before they begin. Rows that wait for each other
        // are on different levels.
        void build(int n, int lo, int hi, const Ints& start, const Ints& index, const std::vector<float>& values, bool backwards) {
            Ints level(n, 0), order(hi - lo);
            levels = 0;
            for (int q = lo; q < hi; q++) {
                const int i = backwards ? hi - 1 - (q - lo) : q;
                for (int p = start[i]; p < start[i + 1]; p++) if (index[p] >= lo && index[p] < hi) level[i] = std::max(level[i], level[index[p]] + 1);
                levels = std::max(levels, level[i] + 1);
            }
            std::iota(order.begin(), order.end(), lo);
            n = hi - lo;
            const int zero = level.size();
            std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return level[a] != level[b] ? level[a] < level[b] : start[a + 1] - start[a] > start[b + 1] - start[b]; });
            for (int k = 0; k < n;) {
                int end = k;
                while (end < n && level[order[end]] == level[order[k]]) end++;
                for (; k < end;) {
                    const int rows = end - k >= S ? S : 1, length = start[order[k] + 1] - start[order[k]];
                    slices.push_back({(int)row.size(), rows, length, (int)value.size()});
                    for (int l = 0; l < rows; l++) row.push_back(order[k + l]);
                    for (int e = 0; e < length; e++) for (int l = 0; l < rows; l++) {
                        const int i = order[k + l], p = start[i] + e;
                        const bool there = p < start[i + 1];
                        other.push_back(there ? index[p] : zero);           // the place behind the last holds a zero
                        value.push_back(there ? values[p] : 0);
                    }
                    k += rows;
                }
            }
        }
        void run(float* w) const {
            for (const Slice& s : slices) {
                const float* v = &value[s.at];
                const int *o = &other[s.at], *r = &row[s.first];
                if (s.rows == S) {
                    if (s.length == 0) continue;
                    Sixteen all = Sixteen::gather(w, r);
                    for (int e = 0; e < s.length; e++, v += S, o += S) all.less(v, Sixteen::gather(w, o));
                    float sum[S];
                    all.store(sum);
                    for (int l = 0; l < S; l++) w[r[l]] = sum[l];
                } else {
                    float sum = w[r[0]];
                    for (int e = 0; e < s.length; e++) sum -= v[e] * w[o[e]];
                    w[r[0]] = sum;
                }
            }
        }
    };
    int n = 0;
    std::vector<Side> down, up;                 // a part each: the threads' own, then the top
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
        for (int k = 0; k < parts; k++) { down[k].build(n, from[k], from[k + 1], by_row, index, values, false); up[k].build(n, from[k], from[k + 1], start, row, value, true); }
    }
};

// A sparse matrix in slices of sixteen rows, sorted by length within windows of 64, for y = A x in f32.
struct SlicedMatrix {
    static const int S = 16, window = 64;
    int n = 0;
    Ints row, start, length, other, from;       // from: place -> entry of the caller's matrix, or -1
    std::vector<float> value;
    void build(const Rows& rows) {
        n = rows.n;
        row.resize(n);
        std::iota(row.begin(), row.end(), 0);
        for (int w = 0; w < n; w += window) std::stable_sort(row.begin() + w, row.begin() + std::min(n, w + window), [&](int a, int b) { return rows.start[a + 1] - rows.start[a] > rows.start[b + 1] - rows.start[b]; });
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
                from.push_back(there ? p : -1);
            }
        }
        value.assign(other.size(), 0);
    }
    // Slices first to last; a slice's rows lie in the window it was cut from.
    void fill(const double* values, int first, int last) {
        const int *at = from.data(), end = last < (int)start.size() ? start[last] : other.size();
        float* to = value.data();
#pragma omp simd
        for (int k = start[first]; k < end; k++) { const float v = float(values[std::max(at[k], 0)]); to[k] = at[k] < 0 ? 0 : v; }     // loaded either way: no branch
    }
    // x and y have n + 1 places; x[n] is zero. y = scale (A x).
    void multiply(const float* x, const float* scale, float* y, int first, int last) const {
        for (int s = first; s < last; s++) {
            const float* v = &value[start[s]];
            const int *o = &other[start[s]], *r = &row[s * S];
            Sixteen all = Sixteen::zero();
            for (int e = 0; e < length[s]; e++, v += S, o += S) all.more(v, Sixteen::gather(x, o));
            float sum[S];
            all.store(sum);
            for (int l = 0; l < S; l++) y[r[l]] = sum[l] * scale[r[l]];
        }
    }
};
