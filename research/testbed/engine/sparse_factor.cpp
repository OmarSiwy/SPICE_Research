// See sparse_factor.hpp.
#include "sparse_factor.hpp"
#include <algorithm>
#include <cmath>
#include <functional>
#include <queue>

bool SparseFactor::factor(const Rows& rows, const double* values, const Ints& order, double cut) {
    n = rows.n;
    inverse_start.clear();
    step_of.resize(n);
    for (int k = 0; k < n; k++) step_of[order[k]] = k;
    start.assign(1, 0);
    row.clear(); value.clear();
    inverse.resize(n);
    products = 0;
    // Column k of L waits in the list of the row it meets next; `at[k]` is its place there.
    Ints first(n, -1), next(n, -1), at(n, 0), touched, mark(n, -1);
    Vec dense(n, 0), pivot(n);
    for (int j = 0; j < n; j++) {
        touched.clear();
        double diagonal = 0;
        const int u = order[j];
        for (int p = rows.start[u]; p < rows.start[u + 1]; p++) {
            const int i = step_of[rows.column[p]];
            if (i == j) diagonal += values[p];
            else if (i > j) { if (mark[i] != j) { mark[i] = j; dense[i] = 0; touched.push_back(i); } dense[i] += values[p]; }
        }
        for (int k = first[j]; k >= 0;) {
            const int after = next[k], from = at[k], end = start[k + 1];
            const double scaled = value[from] * pivot[k];
            diagonal -= scaled * value[from];
            for (int p = from + 1; p < end; p++) {
                const int i = row[p];
                if (mark[i] != j) { mark[i] = j; dense[i] = 0; touched.push_back(i); }
                dense[i] -= scaled * value[p];
            }
            products += end - from;
            if (from + 1 < end) { at[k] = from + 1; next[k] = first[row[from + 1]]; first[row[from + 1]] = k; }
            k = after;
        }
        if (!(diagonal > 0) || !std::isfinite(diagonal)) return false;
        pivot[j] = diagonal;
        inverse[j] = float(1 / diagonal);
        std::sort(touched.begin(), touched.end());
        for (int i : touched) { const double l = dense[i] / diagonal; if (std::fabs(l) >= cut && l != 0) { row.push_back(i); value.push_back(float(l)); } }
        start.push_back(row.size());
        if (start[j] < start[j + 1]) { at[j] = start[j]; next[j] = first[row[start[j]]]; first[row[start[j]]] = j; }
    }
    return true;
}

void SparseFactor::invert(double cut) {
    inverse_start.assign(1, 0);
    inverse_row.clear();
    inverse_value.clear();
    Vec dense(n, 0);
    Ints mark(n, -1);
    for (int j = 0; j < n; j++) {
        // L z = e_j, forwards over the rows that are met.
        std::priority_queue<int, Ints, std::greater<int>> waiting;
        dense[j] = 1;
        mark[j] = j;
        waiting.push(j);
        while (!waiting.empty()) {
            const int k = waiting.top();
            waiting.pop();
            const double z = dense[k];
            if (std::fabs(z) < cut) continue;
            inverse_row.push_back(k);
            inverse_value.push_back(float(z));
            for (int p = start[k]; p < start[k + 1]; p++) {
                const int i = row[p];
                if (mark[i] != j) { mark[i] = j; dense[i] = 0; waiting.push(i); }
                dense[i] -= value[p] * z;
            }
        }
        inverse_start.push_back(inverse_row.size());
    }
}

int SparseFactor::levels() const {
    Ints level(n, 1);
    int most = 0;
    for (int j = 0; j < n; j++) {
        most = std::max(most, level[j]);
        for (int p = start[j]; p < start[j + 1]; p++) level[row[p]] = std::max(level[row[p]], level[j] + 1);
    }
    return most;
}

void SparseFactor::solve(double* y) const {
    work.resize(n);
    float* w = work.data();
    for (int i = 0; i < n; i++) w[step_of[i]] = float(y[i]);
    if (!inverse_start.empty()) {
        static thread_local std::vector<float> middle;
        middle.assign(n, 0);
        for (int j = 0; j < n; j++) for (int p = inverse_start[j]; p < inverse_start[j + 1]; p++) middle[inverse_row[p]] += inverse_value[p] * w[j];
        for (int j = 0; j < n; j++) middle[j] *= inverse[j];
        for (int j = 0; j < n; j++) { float x = 0; for (int p = inverse_start[j]; p < inverse_start[j + 1]; p++) x += inverse_value[p] * middle[inverse_row[p]]; w[j] = x; }
        for (int i = 0; i < n; i++) y[i] = w[step_of[i]];
        return;
    }
    for (int j = 0; j < n; j++) {
        const float x = w[j];
        for (int p = start[j]; p < start[j + 1]; p++) w[row[p]] -= value[p] * x;
        w[j] = x * inverse[j];
    }
    for (int j = n - 1; j >= 0; j--) {
        float x = w[j];
        for (int p = start[j]; p < start[j + 1]; p++) x -= value[p] * w[row[p]];
        w[j] = x;
    }
    for (int i = 0; i < n; i++) y[i] = w[step_of[i]];
}

bool SparseLU::factor(const Rows& rows, const double* values, const Ints& order, double cut) {
    n = rows.n;
    step_of.resize(n);
    for (int k = 0; k < n; k++) step_of[order[k]] = k;
    lower_start.assign(1, 0); upper_start.assign(1, 0);
    lower.clear(); upper.clear(); lower_value.clear(); upper_value.clear();
    inverse.resize(n);
    products = 0;
    Vec dense(n, 0), pivots(n);
    Ints mark(n, -1), above;
    for (int i = 0; i < n; i++) {
        std::priority_queue<int, Ints, std::greater<int>> below;
        above.clear();
        dense[i] = 0;
        mark[i] = i;
        auto meet = [&](int j) { if (mark[j] == i) return; mark[j] = i; dense[j] = 0; if (j < i) below.push(j); else above.push_back(j); };
        const int u = order[i];
        for (int p = rows.start[u]; p < rows.start[u + 1]; p++) { const int j = step_of[rows.column[p]]; meet(j); dense[j] += values[p]; }
        while (!below.empty()) {
            const int k = below.top();
            below.pop();
            const double l = dense[k] / pivots[k];
            if (std::fabs(l) < cut) continue;
            lower.push_back(k);
            lower_value.push_back(float(l));
            for (int p = upper_start[k]; p < upper_start[k + 1]; p++) { meet(upper[p]); dense[upper[p]] -= l * upper_value[p]; }
            products += upper_start[k + 1] - upper_start[k];
        }
        const double pivot = pivots[i] = dense[i];
        double largest = std::fabs(pivot);
        for (int j : above) largest = std::max(largest, std::fabs(dense[j]));
        if (!std::isfinite(pivot) || !(std::fabs(pivot) > 1e-3 * largest)) return false;
        inverse[i] = float(1 / pivot);
        std::sort(above.begin(), above.end());
        for (int j : above) if (dense[j] != 0 && std::fabs(dense[j]) >= cut * std::fabs(pivot)) { upper.push_back(j); upper_value.push_back(float(dense[j])); }
        lower_start.push_back(lower.size());
        upper_start.push_back(upper.size());
    }
    return true;
}

void SparseLU::solve(double* y) const {
    work.resize(n);
    float* w = work.data();
    for (int i = 0; i < n; i++) w[step_of[i]] = float(y[i]);
    for (int i = 0; i < n; i++) { float t = w[i]; for (int p = lower_start[i]; p < lower_start[i + 1]; p++) t -= lower_value[p] * w[lower[p]]; w[i] = t; }
    for (int i = n - 1; i >= 0; i--) { float t = w[i]; for (int p = upper_start[i]; p < upper_start[i + 1]; p++) t -= upper_value[p] * w[upper[p]]; w[i] = t * inverse[i]; }
    for (int i = 0; i < n; i++) y[i] = w[step_of[i]];
}
