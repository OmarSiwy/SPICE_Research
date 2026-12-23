// May the tree that combined's solver works in (parts.hpp, cut from the thinned device-free L) serve a thinned L U of the matrix
// itself at long steps? What such a factor has to leave out because it joins two parts, and what that costs in directions.
//
//   crossing <dump> <parts,parts,...> [cut] [dump the tree is cut from: a run cuts it once, at its first length] [order file]
// (23 Dec: the tree of tops of combined 796c9f40; the parts and one top of 21c0fb6 before.)
//
// A dump is that of `mx-incomplete ... dump= dump_at=`: the held matrix, then the exact one
#include "common.hpp"
#include "../../testbed/engine/parts.hpp"
#include <array>
#include <cstring>

// Directions of GMRES from nothing until the preconditioned residual is under 1e-5 of the solution so far, at the worst node.
static int directions(const Rows& rows, const Vec& a, const Vec& b, const std::function<void(double*)>& held) {
    const int n = rows.n, most = 100;
    std::vector<Vec> z, c;
    Vec r = b, x(n, 0), part;
    std::vector<Vec> t;
    for (int k = 0; k < most; k++) {
        Vec d = r;
        held(d.data());
        double worst = 0, reach = 0;
        for (int i = 0; i < n; i++) { worst = std::max(worst, std::fabs(d[i])); reach = std::max(reach, std::fabs(x[i])); }
        if (k && worst <= 1e-5 * reach) return k + 1;
        Vec q(n);
        for (int i = 0; i < n; i++) { double v = 0; for (int p = rows.start[i]; p < rows.start[i + 1]; p++) v += a[p] * d[rows.column[p]]; q[i] = v / a[std::lower_bound(rows.column.begin() + rows.start[i], rows.column.begin() + rows.start[i + 1], i) - rows.column.begin()]; }
        for (int twice = 0; twice < 2; twice++) for (size_t j = 0; j < c.size(); j++) { double f = 0; for (int i = 0; i < n; i++) f += q[i] * c[j][i]; for (int i = 0; i < n; i++) { q[i] -= f * c[j][i]; d[i] -= f * z[j][i]; } }
        const double size = norm(q);
        double along = 0;
        for (int i = 0; i < n; i++) { q[i] /= size; d[i] /= size; }
        for (int i = 0; i < n; i++) along += q[i] * r[i] / a[std::lower_bound(rows.column.begin() + rows.start[i], rows.column.begin() + rows.start[i + 1], i) - rows.column.begin()];
        for (int i = 0; i < n; i++) x[i] += along * d[i];
        Vec ax(n);
        residual(rows, a, x.data(), b.data(), r.data());
        z.push_back(d); c.push_back(q);
    }
    return most;
}

int main(int argc, char** argv) {
    if (argc < 3) stop("crossing <dump> <parts,...> [cut]");
    const Sequence s = read_sequence(argv[1]);
    const double cut = argc > 3 ? std::atof(argv[3]) : 1e-3;
    const Sequence first = argc > 4 ? read_sequence(argv[4]) : s;
    if (first.rows.column != s.rows.column) stop("another circuit");
    const int n = s.rows.n;
    std::string list = argv[2];
    for (char* word = std::strtok(&list[0], ","); word; word = std::strtok(nullptr, ",")) {
        Ints order = order_for(s.rows, argc > 5 ? argv[5] : "");
        SparseFactor l;
        if (!l.factor(first.rows, first.values[0].data(), order, cut)) stop("not positive");
        Parts parts;
        parts.cut(l, Vec(n, 20), std::atoi(word), order);
        Ints step(n);
        for (int k = 0; k < n; k++) step[order[k]] = k;
        // Both matrices in the parts' order, and the exact one without what joins two parts.
        Rows rows; rows.n = n; rows.start.assign(1, 0);
        Vec held, exact, apart, b(n);
        long joined = 0, small = 0, all = 0;
        double largest = 0;
        for (int k = 0; k < n; k++) {
            const int u = order[k];
            b[k] = s.right[1][u];
            std::vector<std::array<double, 3>> line;
            double diagonal = 0;
            for (int p = s.rows.start[u]; p < s.rows.start[u + 1]; p++) { line.push_back({(double)step[s.rows.column[p]], s.values[0][p], s.values[1][p]}); if (s.rows.column[p] == u) diagonal = std::fabs(s.values[1][p]); }
            std::sort(line.begin(), line.end());
            for (const auto& e : line) {
                const int j = int(e[0]), mine = parts.node_of[k], its = parts.node_of[j];
                const bool crosses = !parts.above(mine, its) && !parts.above(its, mine);
                rows.column.push_back(j); held.push_back(e[1]); exact.push_back(e[2]); apart.push_back(crosses ? 0 : e[2]);
                all++;
                if (crosses && e[2] != 0) { joined++; const double size = std::fabs(e[2]) / diagonal; largest = std::max(largest, size); small += size < 1e-3; }
            }
            rows.start.push_back(rows.column.size());
        }
        Ints same(n);
        std::iota(same.begin(), same.end(), 0);
        SparseLU whole, by_parts;
        SparseFactor free_;
        const bool good = whole.factor(rows, exact.data(), same, cut), good_parts = by_parts.factor(rows, apart.data(), same, cut);
        free_.factor(rows, held.data(), same, cut);
        std::printf("%s, %d parts, above them %d of %d rows: %ld of %ld entries join two parts, %ld under 1e-3 of the row's diagonal, the largest %.2g of it; directions: device-free %d, whole %d, whole by parts %d; entries %zu, %zu\n",
            argv[1], parts.count, n - parts.node[parts.count - 1].to, n, joined, all, small, largest, directions(rows, exact, b, [&](double* v) { free_.solve(v); }), good ? directions(rows, exact, b, [&](double* v) { whole.solve(v); }) : -1,
            good_parts ? directions(rows, exact, b, [&](double* v) { by_parts.solve(v); }) : -1, whole.entries(), by_parts.entries());
    }
}
