// See fronts.hpp. The kernels are written for AVX-512 with fused products (FRONTS_NO_FUSED turns the fusing off). Without
// it, plain loops stand in: the same counts, no speed.
#include "fronts.hpp"
#include "run.hpp"
#include "amd.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#ifdef __AVX512F__
#include <immintrin.h>
#endif
#include <type_traits>

namespace {

template <class T> struct Wide;
#ifndef __AVX512F__
template <class T> struct Wide {
    static constexpr int lanes = 64 / sizeof(T);
    struct V { T at[lanes]; };
    using M = std::conditional_t<sizeof(T) == 8, uint8_t, uint16_t>;
    template <class F> static V each(F f) { V v; for (int i = 0; i < lanes; i++) v.at[i] = f(i); return v; }
    static V load(const T* p) { return each([&](int i) { return p[i]; }); }
    static V load(M m, const T* p) { return each([&](int i) { return m >> i & 1 ? p[i] : T(0); }); }
    static void store(T* p, V v) { for (int i = 0; i < lanes; i++) p[i] = v.at[i]; }
    static void store(M m, T* p, V v) { for (int i = 0; i < lanes; i++) if (m >> i & 1) p[i] = v.at[i]; }
    static V all(T x) { return each([&](int) { return x; }); }
    static V zero() { return all(0); }
    static V sub(V a, V b) { return each([&](int i) { return a.at[i] - b.at[i]; }); }
    static V mul(V a, V b) { return each([&](int i) { return a.at[i] * b.at[i]; }); }
    static V add_product(V s, V a, V b) { return each([&](int i) { return s.at[i] + a.at[i] * b.at[i]; }); }
    static T sum(V v) { T t = 0; for (T x : v.at) t += x; return t; }
};
#else
template <> struct Wide<double> {
    using V = __m512d; using M = __mmask8;
    static constexpr int lanes = 8;
    static V load(const double* p) { return _mm512_loadu_pd(p); }
    static V load(M m, const double* p) { return _mm512_maskz_loadu_pd(m, p); }
    static void store(double* p, V v) { _mm512_storeu_pd(p, v); }
    static void store(M m, double* p, V v) { _mm512_mask_storeu_pd(p, m, v); }
    static V all(double x) { return _mm512_set1_pd(x); }
    static V zero() { return _mm512_setzero_pd(); }
    static V sub(V a, V b) { return _mm512_sub_pd(a, b); }
    static V mul(V a, V b) { return _mm512_mul_pd(a, b); }
#ifdef FRONTS_NO_FUSED
    static V add_product(V s, V a, V b) { return _mm512_add_pd(s, _mm512_mul_pd(a, b)); }
#else
    static V add_product(V s, V a, V b) { return _mm512_fmadd_pd(a, b, s); }
#endif
    static double sum(V v) { return _mm512_reduce_add_pd(v); }
};
template <> struct Wide<float> {
    using V = __m512; using M = __mmask16;
    static constexpr int lanes = 16;
    static V load(const float* p) { return _mm512_loadu_ps(p); }
    static V load(M m, const float* p) { return _mm512_maskz_loadu_ps(m, p); }
    static void store(float* p, V v) { _mm512_storeu_ps(p, v); }
    static void store(M m, float* p, V v) { _mm512_mask_storeu_ps(p, m, v); }
    static V all(float x) { return _mm512_set1_ps(x); }
    static V zero() { return _mm512_setzero_ps(); }
    static V sub(V a, V b) { return _mm512_sub_ps(a, b); }
    static V mul(V a, V b) { return _mm512_mul_ps(a, b); }
#ifdef FRONTS_NO_FUSED
    static V add_product(V s, V a, V b) { return _mm512_add_ps(s, _mm512_mul_ps(a, b)); }
#else
    static V add_product(V s, V a, V b) { return _mm512_fmadd_ps(a, b, s); }
#endif
    static float sum(V v) { return _mm512_reduce_add_ps(v); }
};

#endif

constexpr int COLUMNS = 8, VECTORS = 3;   // the register block: 3 vectors of rows by 8 columns

// C[rows, 0..columns) -= A packed (k by VECTORS * lanes) times B packed (k by COLUMNS).
template <class T, int columns> void tile(int k, const T* a, const T* b, T* c, int64_t ldc, const typename Wide<T>::M* mask) {
    using W = Wide<T>;
    typename W::V s[columns][VECTORS];
#pragma GCC unroll 8
    for (int j = 0; j < columns; j++) for (int v = 0; v < VECTORS; v++) s[j][v] = W::zero();
    for (int p = 0; p < k; p++) {
        const typename W::V a0 = W::load(a), a1 = W::load(a + W::lanes), a2 = W::load(a + 2 * W::lanes);
#pragma GCC unroll 8
        for (int j = 0; j < columns; j++) {
            const typename W::V x = W::all(b[j]);
            s[j][0] = W::add_product(s[j][0], a0, x);
            s[j][1] = W::add_product(s[j][1], a1, x);
            s[j][2] = W::add_product(s[j][2], a2, x);
        }
        a += VECTORS * W::lanes;
        b += COLUMNS;
    }
#pragma GCC unroll 8
    for (int j = 0; j < columns; j++)
        for (int v = 0; v < VECTORS; v++) {
            T* at = c + j * ldc + v * W::lanes;
            if (mask[v]) W::store(mask[v], at, W::sub(W::load(mask[v], at), s[j][v]));
        }
}

template <class T> void tile_of(int columns, int k, const T* a, const T* b, T* c, int64_t ldc, const typename Wide<T>::M* mask) {
    switch (columns) {
        case 8: return tile<T, 8>(k, a, b, c, ldc, mask);
        case 7: return tile<T, 7>(k, a, b, c, ldc, mask);
        case 6: return tile<T, 6>(k, a, b, c, ldc, mask);
        case 5: return tile<T, 5>(k, a, b, c, ldc, mask);
        case 4: return tile<T, 4>(k, a, b, c, ldc, mask);
        case 3: return tile<T, 3>(k, a, b, c, ldc, mask);
        case 2: return tile<T, 2>(k, a, b, c, ldc, mask);
        case 1: return tile<T, 1>(k, a, b, c, ldc, mask);
    }
}

template <class T> typename Wide<T>::M first_lanes(int count) {
    const int lanes = Wide<T>::lanes;
    return count >= lanes ? (typename Wide<T>::M)~0u : count <= 0 ? (typename Wide<T>::M)0 : (typename Wide<T>::M)((1u << count) - 1);
}

} // namespace

template <class T> void subtract_product(int m, int n, int k, const T* a, int lda, const T* b, int ldb, T* c, int ldc, bool lower_only) {
    if (m <= 0 || n <= 0 || k <= 0) return;
    using W = Wide<T>;
    constexpr int rows = VECTORS * W::lanes, block = 240 * 8 / (int)sizeof(T) * 2;   // rows of A at a time: half of L2 at k = 64
    static thread_local std::vector<T> pa, pb;
    pa.resize((size_t)(std::min(m, block) + rows) * k + 64);
    pb.resize((size_t)(n + COLUMNS) * k + 64);
    for (int j = 0; j < n; j += COLUMNS) {
        T* to = &pb[(size_t)j * k];
        const int here = std::min(COLUMNS, n - j);
        for (int q = 0; q < here; q++) { const T* from = b + (size_t)(j + q) * ldb; for (int p = 0; p < k; p++) to[p * COLUMNS + q] = from[p]; }
    }
    for (int i0 = 0; i0 < m; i0 += block) {
        const int height = std::min(block, m - i0);
        for (int i = 0; i < height; i += rows) {
            T* to = &pa[(size_t)i * k];
            const int here = std::min(rows, height - i);
            typename W::M mask[VECTORS];
            for (int v = 0; v < VECTORS; v++) mask[v] = first_lanes<T>(here - v * W::lanes);
            for (int p = 0; p < k; p++) {
                const T* from = a + (size_t)p * lda + i0 + i;
                for (int v = 0; v < VECTORS; v++) W::store(to + v * W::lanes, W::load(mask[v], from + v * W::lanes));
                to += rows;
            }
        }
        for (int j = 0; j < n; j += COLUMNS) {
            const int here = std::min(COLUMNS, n - j);
            const int from = lower_only ? std::max(0, j - i0) / rows * rows : 0;
            for (int i = from; i < height; i += rows) {
                typename W::M mask[VECTORS];
                for (int v = 0; v < VECTORS; v++) mask[v] = first_lanes<T>(height - i - v * W::lanes);
                tile_of<T>(here, k, &pa[(size_t)i * k], &pb[(size_t)j * k], c + (size_t)j * ldc + i0 + i, ldc, mask);
            }
        }
    }
}

namespace {

// y[0..m) -= x a[0..m)
template <class T> inline void subtract_scaled(int m, T x, const T* a, T* y) {
    using W = Wide<T>;
    const typename W::V v = W::all(-x);
    int i = 0;
    for (; i + W::lanes <= m; i += W::lanes) W::store(y + i, W::add_product(W::load(y + i), W::load(a + i), v));
    if (i < m) { const auto mask = first_lanes<T>(m - i); W::store(mask, y + i, W::add_product(W::load(mask, y + i), W::load(mask, a + i), v)); }
}
template <class T> inline void scale(int m, T x, T* y) {
    using W = Wide<T>;
    const typename W::V v = W::all(x);
    int i = 0;
    for (; i + W::lanes <= m; i += W::lanes) W::store(y + i, W::mul(W::load(y + i), v));
    if (i < m) { const auto mask = first_lanes<T>(m - i); W::store(mask, y + i, W::mul(W::load(mask, y + i), v)); }
}

} // namespace

// Three nested widths: 64 for the big update, 16 inside the panel, single columns inside that. In a symmetric front the
// part above the diagonal is not read: U = D L' is formed for the pivots of each block.
template <class T, bool symmetric> bool factor_front(T* f, int n, int k) {
    constexpr int outer = 64, inner = 16;
    static thread_local std::vector<T> across;
    auto at = [&](int r, int c) -> T* { return f + (size_t)c * n + r; };
    for (int j0 = 0; j0 < k; j0 += outer) {
        const int j1 = std::min(k, j0 + outer);
        for (int i0 = j0; i0 < j1; i0 += inner) {
            const int i1 = std::min(j1, i0 + inner);
            for (int j = i0; j < i1; j++) {
                const T pivot = *at(j, j);
                if (!(std::fabs(pivot) > 0) || !std::isfinite(pivot)) return false;
                const T inverse = *at(j, j) = 1 / pivot;
                if (symmetric) {
                    // Row j of U is column j before it is divided.
                    for (int c = j + 1; c < i1; c++) *at(j, c) = *at(c, j);
                    scale<T>(n - j - 1, inverse, at(j + 1, j));
                    for (int c = j + 1; c < i1; c++) subtract_scaled<T>(n - c, *at(j, c), at(c, j), at(c, c));
                } else {
                    scale<T>(n - j - 1, inverse, at(j + 1, j));
                    for (int c = j + 1; c < i1; c++) subtract_scaled<T>(n - j - 1, *at(j, c), at(j + 1, j), at(j + 1, c));
                }
            }
            // The rest of the outer panel.
            if (i1 < j1) {
                for (int c = i1; c < j1; c++) {
                    if (symmetric) for (int j = i0; j < i1; j++) *at(j, c) = *at(c, j) / *at(j, j);
                    else for (int j = i0; j < i1; j++) subtract_scaled<T>(i1 - j - 1, *at(j, c), at(j + 1, j), at(j + 1, c));
                }
                subtract_product<T>(n - i1, j1 - i1, i1 - i0, at(i1, i0), n, at(i0, i1), n, at(i1, i1), n, symmetric);
            }
        }
        if (j1 == n) break;
        const int wide = j1 - j0;
        if (symmetric) {
            across.resize((size_t)wide * (n - j1));
            for (int j = j0; j < j1; j++) { const T d = 1 / *at(j, j); const T* l = at(j1, j); for (int c = 0; c < n - j1; c++) across[(size_t)c * wide + j - j0] = l[c] * d; }
            subtract_product<T>(n - j1, n - j1, wide, at(j1, j0), n, across.data(), wide, at(j1, j1), n, true);
        } else {
            // U's block row: the unit triangle, 16 rows at a time.
            for (int i0 = j0; i0 < j1; i0 += inner) {
                const int i1 = std::min(j1, i0 + inner);
                for (int c = j1; c < n; c++) for (int j = i0; j < i1; j++) subtract_scaled<T>(i1 - j - 1, *at(j, c), at(j + 1, j), at(j + 1, c));
                subtract_product<T>(j1 - i1, n - j1, i1 - i0, at(i1, i0), n, at(i0, j1), n, at(i1, j1), n, false);
            }
            subtract_product<T>(n - j1, n - j1, wide, at(j1, j0), n, at(j0, j1), n, at(j1, j1), n, false);
        }
    }
    return true;
}

template <class T, bool symmetric> bool Fronts<T, symmetric>::factor(const FrontPlan& p, const double* values) {
    plan = &p;
    lower.resize(p.lower_at[p.count]);
    if (!symmetric) upper.resize(p.rows_at[p.count] ? p.lower_at[p.count] : 0);
    front.resize((size_t)p.widest * p.widest);
    stack.resize(p.peak_stack);
    int64_t top = 0;
    std::vector<int> waiting;           // supernodes whose update lies on the stack
    for (int s = 0; s < p.count; s++) {
        const int k = p.width[s], m = p.border[s], n = k + m;
        T* f = front.data();
        std::fill(f, f + (size_t)n * n, T(0));
        for (int e = p.entries_from[s]; e < p.entries_from[s + 1]; e++) { const int q = p.entry_order[e]; f[p.place_of[q]] += (T)values[q]; }
        while (!waiting.empty() && p.parent[waiting.back()] == s) {
            const int c = waiting.back();
            waiting.pop_back();
            const int size = p.border[c];
            top -= (int64_t)size * size;
            const T* from = &stack[top];
            const int* to = &p.local[p.rows_at[c]];
            for (int j = 0; j < size; j++) {
                T* column = f + (size_t)to[j] * n;
                const T* source = from + (size_t)j * size;
                for (int i = symmetric ? j : 0; i < size; i++) column[to[i]] += source[i];
            }
        }
        if (!factor_front<T, symmetric>(f, n, k)) return false;
        T* l = &lower[p.lower_at[s]];
        for (int j = 0; j < k; j++) std::memcpy(l + (size_t)j * n, f + (size_t)j * n, n * sizeof(T));
        if (!symmetric && m) {
            T* u = &upper[p.lower_at[s]];
            for (int j = 0; j < m; j++) for (int i = 0; i < k; i++) u[(size_t)i * m + j] = f[(size_t)(k + j) * n + i];
        }
        if (m) {
            T* to = &stack[top];
            for (int j = 0; j < m; j++) {
                const int from = symmetric ? j : 0;
                std::memcpy(to + (size_t)j * m + from, f + (size_t)(k + j) * n + k + from, (m - from) * sizeof(T));
            }
            top += (int64_t)m * m;
            waiting.push_back(s);
        }
    }
    return true;
}

// The sweeps. One right side reads each column of L once and updates a dense border; W of them put W values in the
// place of one, so that a loaded entry of the factor serves all of them.
template <class T, bool symmetric> template <int W> void Fronts<T, symmetric>::solve_steps(T* y) const {
    using V = Wide<T>;
    constexpr int lanes = V::lanes;
    const FrontPlan& p = *plan;
    static thread_local std::vector<T> buffer;
    buffer.resize((size_t)(p.widest + 1) * W + 64);
    T* b = buffer.data();
    for (int s = 0; s < p.count; s++) {
        const int k = p.width[s], m = p.border[s], n = k + m;
        const T* l = &lower[p.lower_at[s]];
        T* x = y + (size_t)p.first[s] * W;
        const int* row = &p.rows[p.rows_at[s]];
        if constexpr (W == 1) {
            if (m) std::fill(b, b + m, T(0));
            for (int j = 0; j < k; j++) {
                const T* column = l + (size_t)j * n;
                subtract_scaled<T>(k - j - 1, x[j], column + j + 1, x + j + 1);
            }
            int j = 0;
            for (; j + 4 <= k; j += 4) {
                const T* c0 = l + (size_t)j * n + k;
                const typename V::V x0 = V::all(x[j]), x1 = V::all(x[j + 1]), x2 = V::all(x[j + 2]), x3 = V::all(x[j + 3]);
                for (int i = 0; i < m; i += lanes) {
                    const auto mask = first_lanes<T>(m - i);
                    auto t = V::load(mask, b + i);
                    t = V::add_product(t, V::load(mask, c0 + i), x0);
                    t = V::add_product(t, V::load(mask, c0 + n + i), x1);
                    t = V::add_product(t, V::load(mask, c0 + 2 * (size_t)n + i), x2);
                    t = V::add_product(t, V::load(mask, c0 + 3 * (size_t)n + i), x3);
                    V::store(mask, b + i, t);
                }
            }
            for (; j < k; j++) subtract_scaled<T>(m, -x[j], l + (size_t)j * n + k, b);
            for (int i = 0; i < m; i++) y[row[i]] -= b[i];
            for (int q = 0; q < k; q++) if (!symmetric) {} else x[q] *= l[(size_t)q * n + q];
        } else {
            for (int j = 0; j < k; j++) for (int i = j + 1; i < k; i++) subtract_scaled<T>(W, l[(size_t)j * n + i], x + (size_t)j * W, x + (size_t)i * W);
            // Six rows of the border at a time.
            for (int i = 0; i < m; i += 6) {
                const int here = std::min(6, m - i);
                for (int w = 0; w < W; w += lanes) {
                    const auto mask = first_lanes<T>(W - w);
                    typename V::V t[6];
                    for (int r = 0; r < 6; r++) t[r] = V::zero();
                    const T* column = l + k + i;
                    if (here == 6) for (int j = 0; j < k; j++, column += n) {
                        const auto xj = V::load(mask, x + (size_t)j * W + w);
#pragma GCC unroll 6
                        for (int r = 0; r < 6; r++) t[r] = V::add_product(t[r], xj, V::all(column[r]));
                    } else for (int j = 0; j < k; j++, column += n) {
                        const auto xj = V::load(mask, x + (size_t)j * W + w);
                        for (int r = 0; r < here; r++) t[r] = V::add_product(t[r], xj, V::all(column[r]));
                    }
                    for (int r = 0; r < here; r++) { T* to = y + (size_t)row[i + r] * W + w; V::store(mask, to, V::sub(V::load(mask, to), t[r])); }
                }
            }
            if (symmetric) for (int q = 0; q < k; q++) scale<T>(W, l[(size_t)q * n + q], x + (size_t)q * W);
        }
    }
    for (int s = p.count - 1; s >= 0; s--) {
        const int k = p.width[s], m = p.border[s], n = k + m;
        const T* l = &lower[p.lower_at[s]];
        const T* u = symmetric ? l + k : upper.empty() ? nullptr : &upper[p.lower_at[s]];
        const int stride = symmetric ? n : m;
        T* x = y + (size_t)p.first[s] * W;
        const int* row = &p.rows[p.rows_at[s]];
        for (int i = 0; i < m; i++) for (int w = 0; w < W; w++) b[(size_t)i * W + w] = y[(size_t)row[i] * W + w];
        if constexpr (W == 1) {
            int j = 0;
            for (; j + 4 <= k; j += 4) {
                typename V::V t[4];
                for (auto& v : t) v = V::zero();
                const T* c0 = u + (size_t)j * stride;
                for (int i = 0; i < m; i += lanes) {
                    const auto mask = first_lanes<T>(m - i);
                    const auto bi = V::load(mask, b + i);
#pragma GCC unroll 4
                    for (int q = 0; q < 4; q++) t[q] = V::add_product(t[q], V::load(mask, c0 + (size_t)q * stride + i), bi);
                }
                for (int q = 0; q < 4; q++) x[j + q] -= V::sum(t[q]);
            }
            for (; j < k; j++) {
                auto t = V::zero();
                for (int i = 0; i < m; i += lanes) { const auto mask = first_lanes<T>(m - i); t = V::add_product(t, V::load(mask, u + (size_t)j * stride + i), V::load(mask, b + i)); }
                x[j] -= V::sum(t);
            }
            // The pivots' own triangle.
            for (int q = k - 1; q >= 0; q--) {
                if (symmetric) { T t = x[q]; for (int i = q + 1; i < k; i++) t -= l[(size_t)q * n + i] * x[i]; x[q] = t; }
                else { x[q] *= l[(size_t)q * n + q]; subtract_scaled<T>(q, x[q], l + (size_t)q * n, x); }
            }
        } else {
            for (int j = 0; j < k; j += 6) {
                const int here = std::min(6, k - j);
                for (int w = 0; w < W; w += lanes) {
                    const auto mask = first_lanes<T>(W - w);
                    typename V::V t[6];
                    for (int r = 0; r < 6; r++) t[r] = V::zero();
                    const T* c0 = u + (size_t)j * stride;
                    if (here == 6) for (int i = 0; i < m; i++) {
                        const auto bi = V::load(mask, b + (size_t)i * W + w);
#pragma GCC unroll 6
                        for (int r = 0; r < 6; r++) t[r] = V::add_product(t[r], bi, V::all(c0[(size_t)r * stride + i]));
                    } else for (int i = 0; i < m; i++) {
                        const auto bi = V::load(mask, b + (size_t)i * W + w);
                        for (int r = 0; r < here; r++) t[r] = V::add_product(t[r], bi, V::all(c0[(size_t)r * stride + i]));
                    }
                    for (int r = 0; r < here; r++) { T* to = x + (size_t)(j + r) * W + w; V::store(mask, to, V::sub(V::load(mask, to), t[r])); }
                }
            }
            for (int q = k - 1; q >= 0; q--) {
                if (symmetric) { for (int i = q + 1; i < k; i++) subtract_scaled<T>(W, l[(size_t)q * n + i], x + (size_t)i * W, x + (size_t)q * W); }
                else { scale<T>(W, l[(size_t)q * n + q], x + (size_t)q * W); for (int i = 0; i < q; i++) subtract_scaled<T>(W, l[(size_t)q * n + i], x + (size_t)q * W, x + (size_t)i * W); }
            }
        }
    }
}

template <class T, bool symmetric> template <int W> void Fronts<T, symmetric>::solve(double* y) const {
    const FrontPlan& p = *plan;
    static thread_local std::vector<T> work;
    work.resize((size_t)p.n * W);
    for (int i = 0; i < p.n; i++) for (int w = 0; w < W; w++) work[(size_t)p.step_of[i] * W + w] = (T)y[(size_t)i * W + w];
    solve_steps<W>(work.data());
    for (int i = 0; i < p.n; i++) for (int w = 0; w < W; w++) y[(size_t)i * W + w] = work[(size_t)p.step_of[i] * W + w];
}

// ---- symbolic ----

Ints least_degree(const Rows& rows) {
    Ints order(rows.n);
    double control[AMD_CONTROL], info[AMD_INFO];
    amd_defaults(control);
    if (amd_order(rows.n, rows.start.data(), rows.column.data(), order.data(), control, info) < 0) refuse("amd_order failed");
    return order;
}

Ints order_for(const Rows& rows, const std::string& file) {
    if (file.empty()) {
        std::vector<Ints> near(rows.n);
        for (int r = 0; r < rows.n; r++) for (int p = rows.start[r]; p < rows.start[r + 1]; p++) if (rows.column[p] != r) { near[r].push_back(rows.column[p]); near[rows.column[p]].push_back(r); }
        for (auto& a : near) { std::sort(a.begin(), a.end()); a.erase(std::unique(a.begin(), a.end()), a.end()); }
        return StaticLU().order(near);
    }
    Ints order(rows.n), met(rows.n, 0);
    FILE* f = std::fopen(file.c_str(), "rb");
    if (!f || std::fread(order.data(), 4, rows.n, f) != (size_t)rows.n) refuse("no order for " + std::to_string(rows.n) + " unknowns at " + file);
    std::fclose(f);
    for (int v : order) if (v < 0 || v >= rows.n || met[v]++) refuse(file + " is not an order");
    return order;
}

void FrontPlan::build(const Rows& a, const Ints& order, const Relax& relax) {
    n = a.n;
    // The graph of A + A', without the diagonal, by step of `order`.
    Ints at(n);
    for (int k = 0; k < n; k++) at[order[k]] = k;
    std::vector<int64_t> start(n + 1, 0);
    for (int r = 0; r < n; r++) for (int p = a.start[r]; p < a.start[r + 1]; p++) if (a.column[p] != r) { start[at[r] + 1]++; start[at[a.column[p]] + 1]++; }
    for (int k = 0; k < n; k++) start[k + 1] += start[k];
    Ints near(start[n]);
    { auto next = start; for (int r = 0; r < n; r++) for (int p = a.start[r]; p < a.start[r + 1]; p++) if (a.column[p] != r) { near[next[at[r]]++] = at[a.column[p]]; near[next[at[a.column[p]]]++] = at[r]; } }
    // The elimination tree (Liu), then the count of each column by walking up each row's subtree.
    Ints up(n, -1), ancestor(n, -1), mark(n, -1), below(n, 0);
    for (int k = 0; k < n; k++)
        for (auto e = start[k]; e < start[k + 1]; e++) {
            int v = near[e];
            if (v >= k) continue;
            while (ancestor[v] != -1 && ancestor[v] != k) { const int next = ancestor[v]; ancestor[v] = k; v = next; }
            if (ancestor[v] == -1) { ancestor[v] = k; up[v] = k; }
        }
    for (int k = 0; k < n; k++) {
        mark[k] = k;
        for (auto e = start[k]; e < start[k + 1]; e++) for (int v = near[e]; v < k && mark[v] != k; v = up[v]) { mark[v] = k; below[v]++; }
    }
    exact_pairs = 0; exact_stored = n;
    for (int k = 0; k < n; k++) { exact_pairs += double(below[k]) * below[k]; exact_stored += 2 * (int64_t)below[k]; }
    // Fundamental supernodes: a step joins its only child when their columns nest.
    Ints children(n, 0), node_of(n);
    for (int k = 0; k < n; k++) if (up[k] >= 0) children[up[k]]++;
    std::vector<Ints> steps;            // a supernode's steps, ascending
    Ints group_parent;
    { Ints child(n, -1);
      for (int k = 0; k < n; k++) if (up[k] >= 0) child[up[k]] = k;
      for (int k = 0; k < n; k++) {
          if (children[k] == 1 && below[child[k]] == below[k] + 1) { node_of[k] = node_of[child[k]]; steps[node_of[k]].push_back(k); }
          else { node_of[k] = steps.size(); steps.push_back({k}); }
      } }
    const int groups = steps.size();
    group_parent.assign(groups, -1);
    Ints wide(groups), high(groups);
    for (int g = 0; g < groups; g++) { const int last = steps[g].back(); wide[g] = steps[g].size(); high[g] = below[last]; group_parent[g] = up[last] < 0 ? -1 : node_of[up[last]]; }
    // Merge children into parents while the explicit zeros stay few. Supernodes are numbered children first.
    std::vector<Ints> kids(groups);
    std::vector<double> zeros(groups, 0);
    std::vector<char> gone(groups, 0);
    for (int g = 0; g < groups; g++) if (group_parent[g] >= 0) kids[group_parent[g]].push_back(g);
    for (int g = 0; g < groups; g++) {
        Ints left = kids[g], kept;
        std::sort(left.begin(), left.end(), [&](int x, int y) { return high[x] != high[y] ? high[x] > high[y] : x < y; });
        for (size_t q = 0; q < left.size(); q++) {
            const int c = left[q];
            const double extra = zeros[c] + zeros[g] + double(wide[c]) * (wide[g] + high[g] - high[c]);
            const int together = wide[c] + wide[g];
            const double size = double(together) * (together + 1) / 2 + double(together) * high[g];
            const double share = extra / size;
            const bool merge = together <= relax.always || share < (together <= 16 ? relax.small : together <= 64 ? relax.middle : relax.large);
            if (!merge) { kept.push_back(c); continue; }
            wide[g] = together;
            zeros[g] = extra;
            gone[c] = 1;
            steps[g].insert(steps[g].end(), steps[c].begin(), steps[c].end());
            Ints().swap(steps[c]);
            for (int d : kids[c]) kept.push_back(d);
        }
        std::sort(steps[g].begin(), steps[g].end());
        kids[g] = kept;
    }
    // Postorder of what is left, the child with the largest update last, so that the stack stays low.
    Ints sequence, path, next_kid(groups, 0);
    for (int g = 0; g < groups; g++) if (!gone[g]) std::sort(kids[g].begin(), kids[g].end(), [&](int x, int y) { return high[x] != high[y] ? high[x] < high[y] : x < y; });
    for (int g = 0; g < groups; g++) {
        if (gone[g] || group_parent[g] >= 0) continue;
        path.push_back(g);
        while (!path.empty()) {
            const int v = path.back();
            if (next_kid[v] < (int)kids[v].size()) path.push_back(kids[v][next_kid[v]++]);
            else { sequence.push_back(v); path.pop_back(); }
        }
    }
    count = sequence.size();
    unknown_at.clear(); step_of.assign(n, 0);
    first.resize(count); width.resize(count); border.resize(count); parent.assign(count, -1);
    Ints number(groups, -1), super_of(n);
    for (int s = 0; s < count; s++) {
        const int g = sequence[s];
        number[g] = s;
        first[s] = unknown_at.size();
        width[s] = steps[g].size();
        for (int k : steps[g]) { super_of[unknown_at.size()] = s; step_of[order[k]] = unknown_at.size(); unknown_at.push_back(order[k]); }
        for (int c : kids[g]) parent[number[c]] = s;
    }
    // The border rows, children first.
    rows.clear(); rows_at.assign(count + 1, 0); lower_at.assign(count + 1, 0);
    std::vector<Ints> child_list(count);
    for (int s = 0; s < count; s++) if (parent[s] >= 0) child_list[parent[s]].push_back(s);
    std::fill(mark.begin(), mark.end(), -1);
    Ints gathered, place(n, -1), height(count, 1);
    local.clear();
    pairs = 0; stored = 0; widest = 0; levels = 0;
    for (int s = 0; s < count; s++) {
        const int end = first[s] + width[s];
        gathered.clear();
        auto add = [&](int k) { if (k >= end && mark[k] != s) { mark[k] = s; gathered.push_back(k); } };
        for (int k = first[s]; k < end; k++) { const int o = at[unknown_at[k]]; for (auto e = start[o]; e < start[o + 1]; e++) add(step_of[order[near[e]]]); }
        for (int c : child_list[s]) { for (auto e = rows_at[c]; e < rows_at[c + 1]; e++) add(rows[e]); height[s] = std::max(height[s], height[c] + 1); }
        levels = std::max(levels, height[s]);
        std::sort(gathered.begin(), gathered.end());
        border[s] = gathered.size();
        rows.insert(rows.end(), gathered.begin(), gathered.end());
        rows_at[s + 1] = rows.size();
        const int f = width[s] + border[s];
        lower_at[s + 1] = lower_at[s] + (int64_t)f * width[s];
        widest = std::max(widest, f);
        for (int j = 0; j < width[s]; j++) pairs += double(f - 1 - j) * (f - 1 - j);
        stored += (int64_t)width[s] * width[s] + 2 * (int64_t)width[s] * border[s];
    }
    // Where each border row lies in the parent's front, and each entry of the matrix in its own.
    local.assign(rows.size(), 0);
    int64_t held = 0;
    peak_stack = 1;
    for (int s = 0; s < count; s++) {
        auto put = [&](int c) { for (auto e = rows_at[c]; e < rows_at[c + 1]; e++) local[e] = rows[e] < first[s] + width[s] ? rows[e] - first[s] : place[rows[e]]; held -= (int64_t)border[c] * border[c]; };
        for (int i = 0; i < border[s]; i++) place[rows[rows_at[s] + i]] = width[s] + i;
        for (int c : child_list[s]) put(c);
        held += (int64_t)border[s] * border[s];
        peak_stack = std::max(peak_stack, held);
    }
    // Fronts are met again to place the entries: an entry belongs to the supernode of its earlier step.
    const int entries = a.column.size();
    front_of.resize(entries); place_of.resize(entries);
    entries_from.assign(count + 1, 0);
    Ints row_of(entries);
    for (int r = 0; r < n; r++) for (int p = a.start[r]; p < a.start[r + 1]; p++) { row_of[p] = r; front_of[p] = super_of[std::min(step_of[r], step_of[a.column[p]])]; entries_from[front_of[p] + 1]++; }
    for (int s = 0; s < count; s++) entries_from[s + 1] += entries_from[s];
    entry_order.resize(entries);
    { Ints next(entries_from.begin(), entries_from.end() - 1); for (int p = 0; p < entries; p++) entry_order[next[front_of[p]]++] = p; }
    for (int s = 0; s < count; s++) {
        const int f = width[s] + border[s];
        for (int i = 0; i < border[s]; i++) place[rows[rows_at[s] + i]] = width[s] + i;
        auto inside = [&](int k) { return k < first[s] + width[s] ? k - first[s] : place[k]; };
        for (int e = entries_from[s]; e < entries_from[s + 1]; e++) { const int p = entry_order[e]; place_of[p] = (int64_t)inside(step_of[a.column[p]]) * f + inside(step_of[row_of[p]]); }
    }
}

template struct Fronts<double, false>;
template struct Fronts<float, false>;
template struct Fronts<double, true>;
template struct Fronts<float, true>;
#define SOLVES(T, S) \
    template void Fronts<T, S>::solve<1>(double*) const; template void Fronts<T, S>::solve<8>(double*) const; template void Fronts<T, S>::solve<16>(double*) const; \
    template void Fronts<T, S>::solve_steps<1>(T*) const; template void Fronts<T, S>::solve_steps<8>(T*) const; template void Fronts<T, S>::solve_steps<16>(T*) const;
SOLVES(double, false) SOLVES(float, false) SOLVES(double, true) SOLVES(float, true)
template void subtract_product<double>(int, int, int, const double*, int, const double*, int, double*, int, bool);
template void subtract_product<float>(int, int, int, const float*, int, const float*, int, float*, int, bool);
template bool factor_front<double, false>(double*, int, int);
template bool factor_front<double, true>(double*, int, int);
template bool factor_front<float, false>(float*, int, int);
template bool factor_front<float, true>(float*, int, int);
