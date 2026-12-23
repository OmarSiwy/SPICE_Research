// The linear system of one window of a layout, solved as the testbed's cg-couple does (by=pencil segment=2 thin=3e-2 single=1):
// GMRES over all steps at once behind one held matrix of the wires, applied as a thinned inverse Y' D^-1 Y in single precision,
// steps coupled in pairs; with and without patches, small dense inverses of the rows that transistors have moved.
//   layout <snapshot> [repeats]          reads <snapshot> and <snapshot>.held       g++ -O2 -std=c++17 -x c++ layout.cu to check it
// Lines, before its first run on a card: README.md of this folder.
#include "both.hpp"
typedef double R;
const int PARTS = 64, MOST = 96, LONG = 64, SIDE = 24;       // sums a dot product; basis; entries a thread takes; the largest patch

// A sparse product with one thread a piece of at most LONG entries and a step: the pieces of a row lie in one block, which
// adds them up. Rows of all held matrices of a stage in one launch.
struct Plan { int blocks; const int *from, *steps_from, *steps_to, *step, *entry, *entry_to, *row, *pieces, *source; const float *value, *scale; };
struct Product {
    Plan p; const float* in; float* out; int W; float unscale;
    HD int place(int b, int t, int& i, int& k, int& wide) const { wide = p.steps_to[b] - p.steps_from[b]; const int many = p.from[b + 1] - p.from[b]; if (t >= many * wide) return 0; i = p.from[b] + t / wide; k = p.step[p.steps_from[b] + t % wide]; return 1; }
    HD void first(int b, int t, float* cell) const { int i, k, wide; if (!place(b, t, i, k, wide)) return; float s = 0; for (int e = p.entry[i]; e < p.entry_to[i]; e++) s += p.value[e] * in[(size_t)p.source[e] * W + k]; cell[t] = s; }
    HD void second(int b, int t, const float* cell) const { int i, k, wide; if (!place(b, t, i, k, wide) || !p.pieces[i]) return; float s = 0; for (int q = 0; q < p.pieces[i]; q++) s += cell[t + q * wide]; out[(size_t)p.row[i] * W + k] = s * p.scale[i]; }
};
struct Patch { int rows, clusters; const int *row, *step, *cluster, *start, *at; const long long* inverse_at; };       // of one stage: by row its step and cluster; by cluster its rows and inverse
struct View {
    int n, W; const int *start, *column; const float *G, *C, *scale, *held_C; const R *a, *q1, *i1;
    R *V, *w; float *gz, *cz, *Z, *right, *middle, *left, *inverse;
};

HD void right_side(const View& s, const float* z, const R* v, int stage, int t) {      // one thread an unknown and step of the stage
    const int half = (s.W + 1 - stage) / 2, u = t / half, k = 2 * (t % half) + stage; const size_t e = (size_t)u * s.W + k; float r = (float)v[e] / s.scale[e];
    if (stage) { float q = 0; for (int p = s.start[u]; p < s.start[u + 1]; p++) if (s.held_C[p] != 0) q += s.held_C[p] * z[(size_t)s.column[p] * s.W + k - 1]; r -= (float)(s.q1[k] + s.i1[k] * s.a[k - 1]) * q; }
    s.right[e] = r;
}
HD void patch_residual(const View& s, const Patch& p, const float* z, int i) {
    const int u = p.row[i], k = p.step[i]; const float a = (float)s.a[k]; float r = s.right[(size_t)u * s.W + k];
    for (int e = s.start[u]; e < s.start[u + 1]; e++) { const size_t at = (size_t)e * s.W + k; r -= (s.G[at] + a * s.C[at]) * z[(size_t)s.column[e] * s.W + k]; }
    s.left[i] = r;
}
HD void patch_apply(const View& s, const Patch& p, float* z, int i) {
    const int c = p.cluster[i], from = p.start[c], m = p.start[c + 1] - from; const float* row = s.inverse + p.inverse_at[c] + (size_t)(i - from) * m; float t = 0;
    for (int j = 0; j < m; j++) t += row[j] * s.left[from + j];
    z[(size_t)p.row[i] * s.W + p.step[i]] += t;
}
HD void product(const View& s, const float* z, int t) { const int u = t / s.W, k = t % s.W; float g = 0, c = 0; for (int p = s.start[u]; p < s.start[u + 1]; p++) { const size_t e = (size_t)p * s.W + k; const float x = z[(size_t)s.column[p] * s.W + k]; g += s.G[e] * x; c += s.C[e] * x; } s.gz[t] = g; s.cz[t] = c; }
HD void through_time(const View& s, int u) { float charge = 0, current = 0; for (int k = 0; k < s.W; k++) { const size_t e = (size_t)u * s.W + k; const float q = s.cz[e], before = (float)s.q1[k] * charge + (float)s.i1[k] * current; current = before + (float)s.a[k] * q; charge = q; s.w[e] = (s.gz[e] + current) * s.scale[e]; } }

// Every round inverts its clusters with exchanges, in single, as they are kept. On a card a warp takes a cluster and a thread a row,
// since most clusters are one row and one thread alone with a large one keeps all the others waiting.
#ifdef CARD
__global__ void invert_(View s, Patch p, float* to) {
    const int i = threadIdx.x % 32, c = (blockIdx.x * PER + threadIdx.x) / 32; if (c >= p.clusters) return;
    const int from = p.start[c], m = p.start[c + 1] - from, k = p.step[from]; if (i >= m) return;
    const unsigned all = ~0u >> (32 - m); const int u = p.row[from + i]; float M[2 * SIDE]; int mine = -1; for (int j = 0; j < 2 * m; j++) M[j] = j == m + i;
    for (int e = s.start[u]; e < s.start[u + 1]; e++) for (int j = 0; j < m; j++) if (s.column[e] == p.row[from + j]) { const size_t at = (size_t)e * s.W + k; M[j] = s.G[at] + (float)s.a[k] * s.C[at]; }
    for (int c1 = 0; c1 < m; c1++) {
        float best = mine < 0 ? fabsf(M[c1]) : -1; int at = i;         // the largest among the rows that were no pivot yet, known to all
        for (int d = 1; d < m; d *= 2) { const float b = __shfl_sync(all, best, (i + d) % m); const int o = __shfl_sync(all, at, (i + d) % m); if (b > best || (b == best && o < at)) { best = b; at = o; } }
        if (i == at) { mine = c1; const float d = 1 / M[c1]; for (int j = 0; j < 2 * m; j++) M[j] *= d; }
        const float f = M[c1]; for (int j = 0; j < 2 * m; j++) { const float x = __shfl_sync(all, M[j], at); if (i != at) M[j] -= f * x; }
    }
    for (int j = 0; j < m; j++) to[p.inverse_at[c] + (size_t)mine * m + j] = M[m + j];
}
static void invert(const View& s, const Patch& p, float* to) { invert_<<<(p.clusters + PER / 32 - 1) / (PER / 32), PER>>>(s, p, to); }
#else
static void invert(const View& s, const Patch& p, float* to) {
  for (int c = 0; c < p.clusters; c++) {
    const int from = p.start[c], m = p.start[c + 1] - from, k = p.step[from]; float M[SIDE][2 * SIDE];
    for (int i = 0; i < m; i++) { for (int j = 0; j < 2 * m; j++) M[i][j] = j == m + i; const int u = p.row[from + i];
        for (int e = s.start[u]; e < s.start[u + 1]; e++) for (int j = 0; j < m; j++) if (s.column[e] == p.row[from + j]) { const size_t at = (size_t)e * s.W + k; M[i][j] = (float)(s.G[at] + s.a[k] * s.C[at]); } }
    for (int c1 = 0; c1 < m; c1++) {
        int best = c1; for (int i = c1 + 1; i < m; i++) if (fabs(M[i][c1]) > fabs(M[best][c1])) best = i;
        if (best != c1) for (int j = 0; j < 2 * m; j++) { const float t = M[c1][j]; M[c1][j] = M[best][j]; M[best][j] = t; }
        const float d = 1 / M[c1][c1]; for (int j = 0; j < 2 * m; j++) M[c1][j] *= d;
        for (int i = 0; i < m; i++) if (i != c1) { const float f = M[i][c1]; if (f != 0) for (int j = 0; j < 2 * m; j++) M[i][j] -= f * M[c1][j]; }
    }
    for (int i = 0; i < m; i++) for (int j = 0; j < m; j++) to[p.inverse_at[c] + (size_t)i * m + j] = M[i][m + j];
  }
}
#endif

#ifdef CARD
__global__ void dots_(View s, int j, R* out) {                 // w with vectors 0..j and itself, a block for each (vector, part)
    __shared__ R cell[PER]; const int part = blockIdx.x % PARTS, i = blockIdx.x / PARTS; const size_t size = (size_t)s.n * s.W, from = size * part / PARTS, to = size * (part + 1) / PARTS;
    const R* v = i <= j ? s.V + i * size : s.w; R t = 0; for (size_t e = from + threadIdx.x; e < to; e += PER) t += v[e] * s.w[e];
    cell[threadIdx.x] = t; for (int d = PER / 2; d; d >>= 1) { __syncthreads(); if (threadIdx.x < d) cell[threadIdx.x] += cell[threadIdx.x + d]; }
    if (threadIdx.x == 0) out[i * PARTS + part] = cell[0];
}
__global__ void leave_(View s, int j, const R* parts) {    // w - sum of h_i V_i, at length one, is vector j + 1
    __shared__ R h[PER]; const int i = threadIdx.x; if (i <= j + 1) { R t = 0; for (int p = 0; p < PARTS; p++) t += parts[i * PARTS + p]; h[i] = t; } __syncthreads();
    const size_t size = (size_t)s.n * s.W, e = blockIdx.x * PER + threadIdx.x; if (e >= size) return; R t = s.w[e]; for (int k = 0; k <= j; k++) t -= h[k] * s.V[k * size + e];
    R left = h[j + 1]; for (int k = 0; k <= j; k++) left -= h[k] * h[k]; s.V[(j + 1) * size + e] = left > 0 ? t / sqrt(left) : 0;
}
#endif

struct Held { std::vector<int> start, row; std::vector<float> value, d; };
struct Packed { std::vector<int> from{0}, steps_from, steps_to, step, entry, entry_to, row, pieces, source; std::vector<float> value, scale;
    // rows: of one held matrix, as lists of (source, value); all of them for the steps `lanes`.
    void add(const std::vector<std::vector<std::pair<int, float>>>& rows, const std::vector<int>& name, const std::vector<float>& by, const std::vector<int>& lanes) {
        if (lanes.empty()) return;
        const int most = PER / lanes.size(), here = step.size(); step.insert(step.end(), lanes.begin(), lanes.end()); int in = 0;
        auto open = [&] { steps_from.push_back(here); steps_to.push_back(here + lanes.size()); in = 0; };
        open();
        for (size_t r = 0; r < rows.size(); r++) {
            const int count = rows[r].size(), each = std::max(LONG, (count + most - 1) / most), parts = std::max(1, (count + each - 1) / each), base = value.size();
            if (in + parts > most) { from.push_back(row.size()); open(); }
            for (auto [c, v] : rows[r]) { source.push_back(c); value.push_back(v); }
            for (int q = 0; q < parts; q++) { entry.push_back(base + q * each); entry_to.push_back(base + std::min(count, (q + 1) * each)); row.push_back(name[r]); pieces.push_back(q ? 0 : parts); scale.push_back(by.empty() ? 1 : by[r]); }
            in += parts;
        }
        from.push_back(row.size());
    }
    Plan plan() const { return {(int)steps_from.size(), put(from), put(steps_from), put(steps_to), put(step), put(entry), put(entry_to), put(row), put(pieces), put(source), put(value), put(scale)}; }
};

int main(int argc, char** argv) {
    FILE *f = argc > 1 ? std::fopen(argv[1], "rb") : nullptr, *g = argc > 1 ? std::fopen((std::string(argv[1]) + ".held").c_str(), "rb") : nullptr; if (!f || !g) return 2;
    bool good = true; auto fill = [&](FILE* from, auto& v, size_t c) { v.resize(c); good = good && std::fread(v.data(), sizeof v[0], c, from) == c; };
    std::vector<int> head, start, column, inside, more, of, place; std::vector<R> stop, a, q1, i1, G, C, b, scale, x_host, held_C;
    fill(f, head, 4); fill(f, stop, 1); const int n = head[0], W = head[1], entries = head[2]; const size_t size = (size_t)n * W;
    fill(f, start, n + 1); fill(f, column, entries); fill(f, inside, entries); fill(f, a, W); fill(f, q1, W); fill(f, i1, W); fill(f, G, (size_t)entries * W); fill(f, C, (size_t)entries * W); fill(f, b, size); fill(f, scale, size); fill(f, x_host, size);
    fill(g, more, 4); if (!good || more[0] != n || more[1] != 2) { std::fprintf(stderr, "not a window of a layout in pairs of steps\n"); return 2; }
    fill(g, of, W); fill(g, place, n); fill(g, held_C, entries); std::vector<Held> held(more[2]);
    for (Held& h : held) { fill(g, h.start, n + 1); fill(g, h.row, h.start[n]); fill(g, h.value, h.start[n]); fill(g, h.d, n); }
    std::vector<int> back(n); for (int u = 0; u < n; u++) back[place[u]] = u;
    struct Rows { std::vector<int> row, step, cluster, start{0}; std::vector<long long> at; } patched[2]; std::vector<float> inverse_host; bool patches = more[3] > 0;
    for (int k = 0; k < more[3]; k++) {
        std::vector<int> two, row, from; fill(g, two, 2); fill(g, row, two[0]); fill(g, from, two[1] + 1); Rows& p = patched[k % 2];
        for (int c = 0; c < two[1]; c++) {
            const int m = from[c + 1] - from[c]; if (m > SIDE) { std::fprintf(stderr, "a patch of %d rows\n", m); return 2; }
            for (int i = from[c]; i < from[c + 1]; i++) { p.row.push_back(row[i]); p.step.push_back(k); p.cluster.push_back(p.start.size() - 1); }
            p.start.push_back(p.row.size()); p.at.push_back(inverse_host.size()); std::vector<float> m2; fill(g, m2, m * m); inverse_host.insert(inverse_host.end(), m2.begin(), m2.end());
        }
    }
    if (!good || std::fgetc(f) != EOF || std::fgetc(g) != EOF) { std::fprintf(stderr, "the snapshot is not what this program reads\n"); return 2; }
    std::string name = card_name();
    // Y by rows (its columns are read as unknowns) and Y' by columns, for the even and the odd steps.
    Packed by_row[2], by_column[2]; std::vector<int> same(n); for (int i = 0; i < n; i++) same[i] = i;
    for (int stage = 0; stage < 2; stage++) for (size_t h = 0; h < held.size(); h++) {
        std::vector<int> lanes; for (int k = stage; k < W; k += 2) if (of[k] == (int)h) lanes.push_back(k);
        std::vector<std::vector<std::pair<int, float>>> r(n), c(n); for (int j = 0; j < n; j++) for (int p = held[h].start[j]; p < held[h].start[j + 1]; p++) { r[held[h].row[p]].push_back({back[j], held[h].value[p]}); c[j].push_back({held[h].row[p], held[h].value[p]}); }
        by_row[stage].add(r, same, held[h].d, lanes); by_column[stage].add(c, back, {}, lanes);
    }
    Plan down[2] = {by_row[0].plan(), by_row[1].plan()}, up[2] = {by_column[0].plan(), by_column[1].plan()}; Patch patch[2];
    for (int s = 0; s < 2; s++) { Rows& p = patched[s]; patch[s] = {(int)p.row.size(), (int)p.at.size(), put(p.row), put(p.step), put(p.cluster), put(p.start), nullptr, put(p.at)}; }
    auto single = [](const std::vector<R>& v) { return put(std::vector<float>(v.begin(), v.end())); };
    View s{n, W, put(start), put(column), single(G), single(C), single(scale), single(held_C), put(a), put(q1), put(i1), room<R>((MOST + 1) * size), room<R>(size), room<float>(size), room<float>(size), room<float>(MOST * size), room<float>(size), room<float>(size), room<float>(std::max(patched[0].row.size(), patched[1].row.size())), put(inverse_host)};
    std::vector<R> r0(size); R first = 0; for (size_t e = 0; e < size; e++) { r0[e] = b[e] * scale[e]; first += r0[e] * r0[e]; } first = std::sqrt(first); for (R& v : r0) v /= first;
    std::printf("== layout on %s: %d unknowns, %d steps, %d entries; %zu held matrices of %d entries, %d and %d blocks a product; patches of %zu and %zu rows; the testbed took %d applications to %g\n", name.c_str(), n, W, entries, held.size(), held[0].start[n], down[0].blocks, up[0].blocks, patched[0].row.size(), patched[1].row.size(), head[3], stop[0]);
#ifdef CARD
    R *far = room<R>(PARTS * (MOST + 2)), *near; ok(cudaHostAlloc(&near, 8 * PARTS * (MOST + 2), 0));
    auto groups = [](size_t c) { return (int)((c + PER - 1) / PER); };
#endif
    auto precondition = [&](int j, bool with) {
        const R* v = s.V + j * size; float* z = s.Z + j * size;
        for (int stage = 0; stage < 2; stage++) {
            const int half = (W + 1 - stage) / 2; EACH(n * half, right_side(s, z, v, stage, i));
            team(down[stage].blocks, Product{down[stage], s.right, s.middle, W, 1}); team(up[stage].blocks, Product{up[stage], s.middle, z, W, 1});
            if (with) { const Patch p = patch[stage]; EACH(p.rows, patch_residual(s, p, z, i)); EACH(p.rows, patch_apply(s, p, z, i)); }
        }
    };
    int used = 0; std::vector<R> y;
    auto solve = [&](bool with) {
        std::vector<std::vector<R>> H; std::vector<R> t{first}, cosine, sine; used = 0;
        while (std::fabs(t.back()) > stop[0] * first && used < MOST) {
            const int j = used; const float* z = s.Z + j * size; precondition(j, with); EACH(n * W, product(s, z, i)); EACH(n, through_time(s, i)); std::vector<R> c(j + 2);
#ifdef CARD
            dots_<<<(j + 2) * PARTS, PER>>>(s, j, far); leave_<<<groups(size), PER>>>(s, j, far);
            ok(cudaMemcpyAsync(near, far, 8 * PARTS * (j + 2), cudaMemcpyDeviceToHost)); wait();
            R left = 0; for (int k = 0; k < PARTS; k++) left += near[(j + 1) * PARTS + k];
            for (int i = 0; i <= j; i++) { for (int k = 0; k < PARTS; k++) c[i] += near[i * PARTS + k]; left -= c[i] * c[i]; }
            c[j + 1] = std::sqrt(std::max(left, 0.));
#else
            for (int i = 0; i <= j; i++) { R d = 0; for (size_t e = 0; e < size; e++) d += s.V[i * size + e] * s.w[e]; c[i] += d; for (size_t e = 0; e < size; e++) s.w[e] -= d * s.V[i * size + e]; }
            R left = 0; for (size_t e = 0; e < size; e++) left += s.w[e] * s.w[e]; c[j + 1] = std::sqrt(left); for (size_t e = 0; e < size; e++) s.V[(j + 1) * size + e] = s.w[e] / c[j + 1];
#endif
            for (int i = 0; i < j; i++) { const R p = cosine[i] * c[i] + sine[i] * c[i + 1]; c[i + 1] = cosine[i] * c[i + 1] - sine[i] * c[i]; c[i] = p; }
            const R l = std::hypot(c[j], c[j + 1]); cosine.push_back(c[j] / l); sine.push_back(c[j + 1] / l); c[j] = l; t.push_back(-sine[j] * t[j]); t[j] *= cosine[j]; H.push_back(c); used++;
        }
        for (int j = used - 1; j >= 0; j--) { for (int i = j + 1; i < used; i++) t[j] -= H[i][j] * t[i]; t[j] /= H[j][j]; }
        y.assign(t.begin(), t.begin() + used);
    };
    auto residual = [&](const std::vector<R>& v) { R sum = 0; std::vector<R> q(n), c(n); for (int k = 0; k < W; k++) for (int r = 0; r < n; r++) {
        R gz = 0, cz = 0; for (int p = start[r]; p < start[r + 1]; p++) { const R z = v[(size_t)column[p] * W + k]; gz += G[(size_t)p * W + k] * z; cz += C[(size_t)p * W + k] * z; }
        const R before = q1[k] * q[r] + i1[k] * c[r]; c[r] = before + a[k] * cz; q[r] = cz; const R d = (b[(size_t)r * W + k] - gz - c[r]) * scale[(size_t)r * W + k]; sum += d * d; } return std::sqrt(sum) / first; };
    int repeats = argc > 2 ? std::atoi(argv[2]) : 60;
#ifndef CARD
    repeats = 1;
#endif
    for (int with = 0; with <= (patches ? 1 : 0); with++) {
        Times t; for (int r = 0; r < repeats; r++) {
#ifdef CARD
            ok(cudaMemcpy(s.V, r0.data(), 8 * size, cudaMemcpyHostToDevice));
#else
            std::memcpy(s.V, r0.data(), 8 * size);
#endif
            wait(); const double began = now(); solve(with); if (r * 6 >= repeats - 1) t.add(now() - began);
        }
        std::vector<float> Z(size * used); get(Z, s.Z); std::vector<R> x(size); for (int j = 0; j < used; j++) for (size_t e = 0; e < size; e++) x[e] += y[j] * Z[j * size + e];
        R apart = 0, large = 0; for (size_t e = 0; e < size; e++) { apart = std::max(apart, std::fabs(x[e] - x_host[e])); large = std::max(large, std::fabs(x_host[e])); }
        std::printf("SOLVE patches %d: %d applications, %.1f us (p10 %.1f, p90 %.1f), %.2f us an application; true residual %.3e of the start (the testbed's %.3e), %.2e V from the testbed's of at most %.2e V\n", with, used, t.at(.5), t.at(.1), t.at(.9), t.at(.5) / used, residual(x), residual(x_host), apart, large);
        std::fflush(stdout);
    }
    if (patches) {
        float* made = room<float>(inverse_host.size()); Times t;
        for (int r = 0; r < repeats; r++) { wait(); const double began = now(); for (int g2 = 0; g2 < 2; g2++) { invert(s, patch[g2], made); } wait(); t.add(now() - began); }
        std::vector<float> got(inverse_host.size()); get(got, made); double off = 0, most = 0; for (size_t i = 0; i < got.size(); i++) { off = std::max(off, (double)std::fabs(got[i] - inverse_host[i])); most = std::max(most, (double)std::fabs(inverse_host[i])); }
        std::printf("INVERT %d clusters: %.1f us, largest difference %.1e of the largest entry\n", patch[0].clusters + patch[1].clusters, t.at(.5), off / most);
    }
#ifdef CARD
    auto each = [&](const char* what, auto launch) { Times alone; for (int i = 0; i < 60; i++) { const double t = now(); launch(); wait(); if (i >= 10) alone.add(now() - t); } const double t = now(); for (int i = 0; i < 100; i++) launch(); wait(); std::printf("  %-16s launch and wait %6.2f us, queued %6.2f us\n", what, alone.at(.5), (now() - t) / 100); };
    const float* z = s.Z; const R* v = s.V; float* z1 = s.Z; const int j = 6; const Patch p = patch[1];
    each("right side, odd", [&] { EACH(n * (W / 2), right_side(s, z, v, 1, i)); }); each("Y", [&] { team(down[0].blocks, Product{down[0], s.right, s.middle, W, 1}); }); each("Y'", [&] { team(up[0].blocks, Product{up[0], s.middle, z1, W, 1}); });
    if (patches) { each("patch residual", [&] { EACH(p.rows, patch_residual(s, p, z, i)); }); each("patch apply", [&] { EACH(p.rows, patch_apply(s, p, z1, i)); }); }
    each("product", [&] { EACH(n * W, product(s, z, i)); }); each("through time", [&] { EACH(n, through_time(s, i)); }); each("dots of 7", [&] { dots_<<<(j + 2) * PARTS, PER>>>(s, j, far); }); each("leave of 7", [&] { leave_<<<groups(size), PER>>>(s, j, far); });
#endif
    return 0;
}
