// What cg-couple holds for a whole circuit: factors of G + s C for real or complex shifts s, their thinned inverses, and
// the time direction of a window of unequal steps made diagonal.
#pragma once
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <complex>

using Complex = std::complex<double>;
using Complexes = std::vector<Complex>;

// (G + s C)^-1 for symmetric G and C, on the testbed's own elimination (StaticLU's pattern): L D L'. With `thin` > 0 its
// form is Y' D^-1 Y, Y = L^-1 without the entries under `thin`: as they are (the share of a volt, as mx-inverse cuts), or
// with `by_energy` once both sides are scaled by the pivots. Two sparse products, no levels. `single`: kept in f32.
// `stop_there`: what is left out feeds nothing further, as in mx-inverse: fewer entries, a coarser inverse.
struct Shifted {
    Complex shift;
    Complexes f;                                    // pivots inverted, U, L as in StaticLU
    Ints start, row;                                // Y by columns
    Complexes value;
    bool thin = false;

    Shifted(const StaticLU& lu, const Vec& G, const Vec& C, Complex s, double cut, bool by_energy = false, bool single = false, bool stop_there = false) : shift(s), f(lu.entries()) {
        const int n = lu.n, m = lu.index.size();
        for (size_t p = 0; p < G.size(); p++) f[lu.entry_of[p]] += G[p] + s * C[p];
        const int* target = lu.targets.data();
        Complex *u = f.data() + n, *l = f.data() + n + m;
        for (int k = 0; k < n; k++) {
            f[k] = 1. / f[k];
            for (int a = lu.start[k]; a < lu.start[k + 1]; a++) { const Complex c = l[a] *= f[k]; for (int b = lu.start[k]; b < lu.start[k + 1]; b++) f[*target++] -= c * u[b]; }
        }
        if (cut <= 0) return;
        thin = true;
        start.assign(1, 0);
        Vec size(n);
        for (int k = 0; k < n; k++) size[k] = std::sqrt(std::abs(f[k]));
        Complexes y(n);
        for (int j = 0; j < n; j++) {               // column j of L^-1 lives on the path from j to the root
            y[j] = 1;
            for (int k = j;; ) {
                const Complex v = y[k];
                y[k] = 0;
                if (k == j || (by_energy ? std::abs(v) * size[k] >= cut * size[j] : std::abs(v) >= cut)) { row.push_back(k); value.push_back(v); }
                if (lu.start[k] == lu.start[k + 1]) break;
                if (!stop_there || k == j || std::abs(v) >= cut) for (int a = lu.start[k]; a < lu.start[k + 1]; a++) y[lu.index[a]] -= l[a] * v;
                k = lu.index[lu.start[k]];
            }
            start.push_back(row.size());
        }
        Complexes().swap(y);
        f.resize(n);
        if (single) for (Complexes* all : {&f, &value}) for (Complex& v : *all) v = Complex((float)v.real(), (float)v.imag());
    }
    // One made elsewhere (research/campaign/card/core/inverse.zig), renumbered from its order of elimination to `lu`'s.
    Shifted(const StaticLU& lu, FILE* made) : thin(true) {
        double weight; unsigned size[2];
        if (std::fread(&weight, 8, 1, made) != 1 || std::fread(size, 4, 2, made) != 2 || (int)size[0] != lu.n) refuse("inverse: no record left, or another circuit's");
        const size_t n = size[0], entries = size[1]; std::vector<unsigned> place(n), from(n + 1); std::vector<unsigned short> others(entries); std::vector<float> values(entries), d(n);
        if (std::fread(place.data(), 4, n, made) != n || std::fread(from.data(), 4, n + 1, made) != n + 1 || std::fread(others.data(), 2, entries, made) != entries || std::fread(values.data(), 4, entries, made) != entries || std::fread(d.data(), 4, n, made) != n) refuse("inverse: a record is cut short");
        Ints theirs(n), ours(n); for (size_t u = 0; u < n; u++) { theirs[lu.place[u]] = place[u]; ours[place[u]] = lu.place[u]; }
        shift = weight; f.resize(n); start.assign(1, 0);
        for (size_t j = 0; j < n; j++) { const unsigned c = theirs[j]; f[j] = d[c]; for (unsigned p = from[c]; p < from[c + 1]; p++) { row.push_back(ours[others[p]]); value.push_back(values[p]); } start.push_back(row.size()); }
    }
    size_t entries() const { return thin ? value.size() : f.size(); }
    void solve(const StaticLU& lu, Complexes& y) const {
        const int n = lu.n, m = lu.index.size();
        static Complexes w, t;
        w.assign(n, 0);
        for (int i = 0; i < n; i++) w[lu.place[i]] = y[i];
        if (thin) {
            t.assign(n, 0);
            for (int j = 0; j < n; j++) for (int p = start[j]; p < start[j + 1]; p++) t[row[p]] += value[p] * w[j];
            for (int k = 0; k < n; k++) t[k] *= f[k];
            for (int j = 0; j < n; j++) { Complex s = 0; for (int p = start[j]; p < start[j + 1]; p++) s += value[p] * t[row[p]]; w[j] = s; }
        } else {
            const Complex *u = f.data() + n, *l = f.data() + n + m;
            for (int k = 0; k < n; k++) for (int a = lu.start[k]; a < lu.start[k + 1]; a++) w[lu.index[a]] -= l[a] * w[k];
            for (int k = n - 1; k >= 0; k--) { Complex s = w[k]; for (int a = lu.start[k]; a < lu.start[k + 1]; a++) s -= u[a] * w[lu.index[a]]; w[k] = s * f[k]; }
        }
        for (int i = 0; i < n; i++) y[i] = w[lu.place[i]];
    }
};

// Square complex matrices by rows, small.
struct Small {
    int n;
    Complexes v;
    explicit Small(int size) : n(size), v((size_t)size * size) {}
    Complex& operator()(int r, int c) { return v[(size_t)r * n + c]; }
    const Complex& operator()(int r, int c) const { return v[(size_t)r * n + c]; }
};
inline Small product(const Small& a, const Small& b) { Small c(a.n); for (int i = 0; i < a.n; i++) for (int k = 0; k < a.n; k++) { const Complex f = a(i, k); if (f != 0.) for (int j = 0; j < a.n; j++) c(i, j) += f * b(k, j); } return c; }
inline Small inverse(Small a) {
    const int n = a.n;
    Small b(n);
    for (int i = 0; i < n; i++) b(i, i) = 1;
    for (int k = 0; k < n; k++) {
        int p = k;
        for (int i = k + 1; i < n; i++) if (std::abs(a(i, k)) > std::abs(a(p, k))) p = i;
        if (a(p, k) == 0.) refuse("a singular matrix in time");
        for (int j = 0; j < n; j++) { std::swap(a(p, j), a(k, j)); std::swap(b(p, j), b(k, j)); }
        const Complex d = 1. / a(k, k);
        for (int j = 0; j < n; j++) { a(k, j) *= d; b(k, j) *= d; }
        for (int i = 0; i < n; i++) if (i != k) { const Complex f = a(i, k); if (f != 0.) for (int j = 0; j < n; j++) { a(i, j) -= f * a(k, j); b(i, j) -= f * b(k, j); } }
    }
    return b;
}
// S = X diag(value) X^-1: Hessenberg form, single-shift QR, back substitution.
inline void eigen(const Small& S, Complexes& values, Small& X) {
    const int n = S.n;
    Small H = S, Z(n);
    for (int i = 0; i < n; i++) Z(i, i) = 1;
    auto rotate = [&](int p, int q, Complex x, Complex y, int from) {      // makes (x, y) at rows p, q into (r, 0)
        const double r = std::hypot(std::abs(x), std::abs(y));
        if (r == 0) return;
        const Complex c = x / r, s = y / r;
        for (int j = from; j < n; j++) { const Complex a = H(p, j), b = H(q, j); H(p, j) = std::conj(c) * a + std::conj(s) * b; H(q, j) = -s * a + c * b; }
        for (int i = 0; i < n; i++) { const Complex a = H(i, p), b = H(i, q); H(i, p) = a * c + b * s; H(i, q) = -a * std::conj(s) + b * std::conj(c); }
        for (int i = 0; i < n; i++) { const Complex a = Z(i, p), b = Z(i, q); Z(i, p) = a * c + b * s; Z(i, q) = -a * std::conj(s) + b * std::conj(c); }
    };
    for (int k = 0; k + 2 < n; k++) for (int i = n - 1; i > k + 1; i--) if (H(i, k) != 0.) rotate(i - 1, i, H(i - 1, k), H(i, k), 0);
    int high = n - 1;
    for (int sweeps = 0; high > 0;) {
        int low = high;
        while (low > 0 && std::abs(H(low, low - 1)) > 1e-15 * (std::abs(H(low, low)) + std::abs(H(low - 1, low - 1)))) low--;
        if (low > 0) H(low, low - 1) = 0;
        if (low == high) { high--; sweeps = 0; continue; }
        if (++sweeps > 300) refuse("no eigenvalues of the matrix in time");
        const Complex a = H(high - 1, high - 1), b = H(high - 1, high), c = H(high, high - 1), d = H(high, high), half = (a - d) / 2., root = std::sqrt(half * half + b * c);
        Complex shift = d - b * c / (std::abs(half + root) > std::abs(half - root) ? half + root : half - root);
        if (sweeps % 20 == 0 || !std::isfinite(std::abs(shift))) shift = d + std::abs(c);
        Complex x = H(low, low) - shift, y = H(low + 1, low);
        for (int k = low; k < high; k++) { rotate(k, k + 1, x, y, 0); if (k + 2 <= high) { x = H(k + 1, k); y = H(k + 2, k); } }
    }
    values.resize(n);
    Small Y(n);
    for (int j = 0; j < n; j++) {
        values[j] = H(j, j);
        Y(j, j) = 1;
        for (int i = j - 1; i >= 0; i--) { Complex t = 0; for (int k = i + 1; k <= j; k++) t += H(i, k) * Y(k, j); Complex d = H(j, j) - H(i, i); if (std::abs(d) < 1e-14 * std::abs(H(j, j))) d = 1e-14 * std::abs(H(j, j)); Y(i, j) = t / d; }
    }
    X = product(Z, Y);
    for (int j = 0; j < n; j++) { double s = 0; for (int i = 0; i < n; i++) s += std::norm(X(i, j)); s = std::sqrt(s); for (int i = 0; i < n; i++) X(i, j) /= s; }
}

// The matrix that turns a window's charges into their currents, I = S Q, step after step; its first step reads the last one
// with weight `alpha`, which makes it diagonalisable whatever the steps are.
struct InTime {
    Complexes shift;
    Small X{0}, back{0};
    double condition = 0, wrong = 0;
    InTime(const std::vector<Lane>& lanes, double alpha) {
        const int w = lanes.size();
        Small left(w), right(w);
        for (int k = 0; k < w; k++) {
            const Formula& f = lanes[k].formula;
            left(k, k) += 1; right(k, k) += f.a;
            const int before = k ? k - 1 : w - 1;
            const double weight = k ? 1 : alpha;
            left(k, before) -= weight * f.i[1]; right(k, before) += weight * f.q[1];
        }
        const Small S = product(inverse(left), right);
        eigen(S, shift, X = Small(w));
        back = inverse(X);
        double a = 0, b = 0, size = 0;
        for (const Complex& v : X.v) a += std::norm(v);
        for (const Complex& v : back.v) b += std::norm(v);
        condition = std::sqrt(a * b);
        Small D(w);
        for (int k = 0; k < w; k++) D(k, k) = shift[k];
        const Small again = product(product(X, D), back);
        for (size_t i = 0; i < S.v.size(); i++) { wrong = std::max(wrong, std::abs(S.v[i] - again.v[i])); size = std::max(size, std::abs(S.v[i])); }
        wrong /= size;
    }
};
