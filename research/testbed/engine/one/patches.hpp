// Small exact blocks behind the held factor, for the program a-one: the rows on which the present matrix has left the held one,
// in clusters, each with the inverse of its own block of the present matrix, in f32. One thread.
//
//     patches.choose(rows, values, held)        before a solve; the clusters of the last solve serve again while they hold every row needed
//     patches.apply(rf, back, z)                after each sweep: z += block^-1 (r - A z) on the patched rows
#pragma once
#include "../linear.hpp"
#include <algorithm>
#include <cmath>
#include <vector>

struct PatchBlocks {
    double far = 0;                         // a row is patched where its entries of A - P sum to more than this share of P's diagonal; 0: none
    int largest = 64, serve = 50;           // rows of a cluster at most; solves a set serves before it is chosen afresh
    long built = 0, asked = 0, rows_seen = 0;

    void choose(const Rows& rows, const Ints& diagonal, const double* values, const float* held) {
        const int n = rows.n;
        asked++;
        need.resize(n); in.resize(n, 0);
        int missing = 0;
        for (int i = 0; i < n; i++) {
            float off = 0;
            for (int p = rows.start[i]; p < rows.start[i + 1]; p++) off += std::fabs(float(values[p]) - held[p]);
            need[i] = off > float(far) * std::fabs(held[diagonal[i]]);
            missing += need[i] & !in[i];
        }
        if (missing || ++served > serve) build(rows, diagonal, values);
        rows_seen += row.size();
        fill(values);
    }
    bool any() const { return !row.empty(); }

    void apply(const float* rf, const float* back, float* z) {
        const int m = row.size();
        for (int k = 0; k < m; k++) {
            const int i = row[k];
            float t = rf[i] * back[i];
            for (int p = start[k]; p < start[k + 1]; p++) t -= value[p] * z[column[p]];
            left[k] = t;
        }
        for (int k = 0; k < alone; k++) z[row[k]] += inverse[k] * left[k];
        for (size_t c = 0; c + 1 < cluster.size(); c++) {
            const int from = cluster[c], size = cluster[c + 1] - from;
            const float* a = &inverse[block[c]];
            for (int i = 0; i < size; i++) { float t = 0; for (int j = 0; j < size; j++) t += a[i * size + j] * left[from + j]; z[row[from + i]] += t; }
        }
    }

private:
    std::vector<char> need, in;
    int served = 0, alone = 0;              // the first `alone` rows are clusters of one
    Ints row, start, entry, column, cluster, block, place;     // cluster: where each larger one begins in `row`; place: entry of a block -> entry of the matrix or -1
    std::vector<float> value, inverse, left;

    void build(const Rows& rows, const Ints& diagonal, const double* values) {
        const int n = rows.n;
        built++; served = 0;
        in = need;
        std::vector<char> seen(n, 0);
        std::vector<Ints> larger;
        row.clear(); cluster.clear(); block.clear(); place.clear();
        for (int s = 0; s < n; s++) {
            if (!in[s] || seen[s]) continue;
            Ints own{s};
            seen[s] = 1;
            for (size_t q = 0; q < own.size(); q++) for (int i = own[q], p = rows.start[i]; p < rows.start[i + 1] && own.size() < (size_t)largest; p++) {
                const int j = rows.column[p];
                if (j == i || !in[j] || seen[j] || !(std::fabs(values[p]) > .05 * std::min(std::fabs(values[diagonal[i]]), std::fabs(values[diagonal[j]])))) continue;
                seen[j] = 1; own.push_back(j);
            }
            if (own.size() == 1) row.push_back(s); else larger.push_back(std::move(own));
        }
        alone = row.size();
        for (int k = 0; k < alone; k++) place.push_back(diagonal[row[k]]);
        for (Ints& own : larger) {
            std::sort(own.begin(), own.end());
            cluster.push_back(row.size()); block.push_back(place.size());
            for (int i : own) for (int j : own) { const auto from = rows.column.begin() + rows.start[i], to = rows.column.begin() + rows.start[i + 1], at = std::lower_bound(from, to, j); place.push_back(at != to && *at == j ? int(at - rows.column.begin()) : -1); }
            row.insert(row.end(), own.begin(), own.end());
        }
        cluster.push_back(row.size());
        start.assign(1, 0); entry.clear(); column.clear();
        for (int i : row) { for (int p = rows.start[i]; p < rows.start[i + 1]; p++) { entry.push_back(p); column.push_back(rows.column[p]); } start.push_back(entry.size()); }
        value.resize(entry.size()); inverse.resize(place.size()); left.resize(row.size());
    }

    void fill(const double* values) {
        for (size_t p = 0; p < entry.size(); p++) value[p] = float(values[entry[p]]);
        for (int k = 0; k < alone; k++) inverse[k] = float(1 / values[place[k]]);
        double a[2 * 64 * 64];
        for (size_t c = 0; c + 1 < cluster.size(); c++) {      // Gauss and Jordan without pivoting: the diagonal rules such a block
            const int m = cluster[c + 1] - cluster[c], w = 2 * m, at = block[c];
            for (int i = 0; i < m; i++) for (int j = 0; j < m; j++) { const int p = place[at + i * m + j]; a[i * w + j] = p < 0 ? 0 : values[p]; a[i * w + m + j] = i == j; }
            for (int k = 0; k < m; k++) {
                const double turn = 1 / a[k * w + k];
                for (int j = k; j < m + k + 1; j++) a[k * w + j] *= turn;
                for (int i = 0; i < m; i++) { const double f = a[i * w + k]; if (i == k || f == 0) continue; for (int j = k; j < m + k + 1; j++) a[i * w + j] -= f * a[k * w + j]; }
            }
            for (int i = 0; i < m; i++) for (int j = 0; j < m; j++) inverse[at + i * m + j] = float(a[i * w + m + j]);
        }
    }
};
