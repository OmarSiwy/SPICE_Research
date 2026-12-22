// What the programs of this folder share: CPU time, matrix sequences, orders, residuals.
#pragma once
#include "../../testbed/engine/counts.hpp"
#include "../../testbed/engine/fronts.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <functional>
#include <string>

inline double cpu() { timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return t.tv_sec + 1e-9 * t.tv_nsec; }
[[noreturn]] inline void stop(const std::string& why) { std::fprintf(stderr, "%s\n", why.c_str()); std::exit(2); }

void refuse(const std::string& why) { stop(why); }   // the engine's way out, which linear.cpp calls

struct Sequence { Rows rows; std::vector<Vec> values, right; };

// A file of layouts.py or of the testbed's `matrices=`; at most `most` matrices of it.
inline Sequence read_sequence(const std::string& path, long most = 1 << 30) {
    Sequence s;
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) stop("no matrices at " + path);
    long header[3];
    if (std::fread(header, 8, 3, f) != 3) stop("short file " + path);
    s.rows.n = header[0];
    s.rows.start.resize(header[0] + 1);
    s.rows.column.resize(header[1]);
    bool good = std::fread(s.rows.start.data(), 4, header[0] + 1, f) == (size_t)header[0] + 1 && std::fread(s.rows.column.data(), 4, header[1], f) == (size_t)header[1];
    for (long k = 0; good && k < std::min(most, header[2]); k++) {
        Vec a(header[1]), b(header[0]);
        good = std::fread(a.data(), 8, a.size(), f) == a.size() && std::fread(b.data(), 8, b.size(), f) == b.size();
        s.values.push_back(std::move(a));
        s.right.push_back(std::move(b));
    }
    std::fclose(f);
    if (!good) stop("short file " + path);
    return s;
}

inline Ints read_order(const std::string& path, int n) {
    Ints order(n);
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f || std::fread(order.data(), 4, n, f) != (size_t)n) stop("no order at " + path);
    std::fclose(f);
    return order;
}

// y = b - A x
inline void residual(const Rows& a, const Vec& values, const double* x, const double* b, double* y) {
    for (int r = 0; r < a.n; r++) {
        double t = b[r];
        for (int p = a.start[r]; p < a.start[r + 1]; p++) t -= values[p] * x[a.column[p]];
        y[r] = t;
    }
}
inline double norm(const Vec& v) { double t = 0; for (double x : v) t += x * x; return std::sqrt(t); }
