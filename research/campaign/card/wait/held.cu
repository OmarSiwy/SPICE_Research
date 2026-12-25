// The held products of one real application, today's form against others: held.cu's program <dump folder> [repeats]
// In: the planes of `trial=dump:<round>` (trial.diff). Out: microseconds a form over every inverse in use, both stages, both
// products, and the largest difference from today's form over the largest value. nvcc -O3 -std=c++20 held.cu
#include <cuda_runtime.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <numeric>
#include <string>
#include <vector>
using std::vector;
#define CHECK(x) do { cudaError_t e_ = (x); if (e_) { printf("%s:%d %s\n", __FILE__, __LINE__, cudaGetErrorString(e_)); exit(1); } } while (0)
struct Piece { uint32_t from, to, row; uint16_t count, upper; };
struct Sizes { uint32_t n, rows, lanes, entries, used, count, in_use, live, matrix_rows, slots; };
template <class T> vector<T> file(const std::string& path) {
  std::ifstream in(path, std::ios::binary | std::ios::ate); if (!in) { printf("no %s\n", path.c_str()); exit(1); }
  vector<T> out(size_t(in.tellg()) / sizeof(T)); in.seekg(0); in.read((char*)out.data(), out.size() * sizeof(T)); return out;
}
template <class T> T* up(const vector<T>& v) { T* p; CHECK(cudaMalloc(&p, std::max<size_t>(v.size(), 1) * sizeof(T))); CHECK(cudaMemcpy(p, v.data(), v.size() * sizeof(T), cudaMemcpyHostToDevice)); return p; }
template <class T> T* room(size_t n) { T* p; CHECK(cudaMalloc(&p, n * sizeof(T))); CHECK(cudaMemset(p, 0, n * sizeof(T))); return p; }
template <class T> vector<T> down(const T* p, size_t n) { vector<T> v(n); CHECK(cudaMemcpy(v.data(), p, n * sizeof(T), cudaMemcpyDeviceToHost)); return v; }

// ---- today's: a thread a step and a piece, one entry after another ----
struct Today { const uint32_t* groups; const Piece* pieces; const uint16_t* others; const float* values; const float* x; float* y; const float* pivot; uint32_t lanes, stage, mask, first; };
template <int Ahead> __global__ void today(Today a) {
  static __shared__ float sums[256];
  int t = threadIdx.x; uint32_t g = a.first + blockIdx.x, index = a.groups[g] + t / 8, lane = t % 8 * 2 + a.stage, count = 0, row = 0;
  if (index < a.groups[g + 1] && (a.mask >> lane & 1)) {
    Piece p = a.pieces[index]; row = p.row; count = p.count;
    const float* from = a.x + (size_t(p.upper) << 16) * a.lanes;
    float sum = 0; uint32_t k = p.from;
    if constexpr (Ahead > 1) for (; k + Ahead <= p.to; k += Ahead) {
      float v[Ahead], x[Ahead]; uint32_t o[Ahead];
#pragma unroll
      for (int i = 0; i < Ahead; i++) { v[i] = a.values[k + i]; o[i] = a.others[k + i]; }
#pragma unroll
      for (int i = 0; i < Ahead; i++) x[i] = from[size_t(o[i]) * a.lanes + lane];
#pragma unroll
      for (int i = 0; i < Ahead; i++) sum = fmaf(v[i], x[i], sum);
    }
    for (; k < p.to; k++) sum = fmaf(a.values[k], from[size_t(a.others[k]) * a.lanes + lane], sum);
    sums[t] = sum;
  }
  __syncthreads();
  if (!count) return;
  float sum = 0; for (uint32_t k = 0; k < count; k++) sum += sums[t + k * 8];
  a.y[size_t(row) * a.lanes + lane] = a.pivot ? sum * a.pivot[row] : sum;
}

// ---- cut: today's threads with the long rows over several groups, their parts added by a second launch (card-long-rows) ----
struct Cut { const uint32_t* groups; const Piece* pieces; const uint32_t* others; const float* values; const float* x; float* y; float* parts; const float* pivot; uint32_t lanes, stage, mask, n; };
__global__ void inParts(Cut a) {
  static __shared__ float sums[256];
  int t = threadIdx.x; uint32_t g = blockIdx.x, index = a.groups[g] + t / 8, lane = t % 8 * 2 + a.stage, count = 0, row = 0;
  if (index < a.groups[g + 1] && (a.mask >> lane & 1)) {
    Piece p = a.pieces[index]; row = p.row; count = p.count; float sum = 0;
    for (uint32_t k = p.from; k < p.to; k++) sum = fmaf(a.values[k], a.x[size_t(a.others[k]) * a.lanes + lane], sum);
    sums[t] = sum;
  }
  __syncthreads();
  if (!count) return;
  float sum = 0; for (uint32_t k = 0; k < count; k++) sum += sums[t + k * 8];
  if (row >= a.n) a.parts[size_t(row - a.n) * a.lanes + lane] = sum; else a.y[size_t(row) * a.lanes + lane] = a.pivot ? sum * a.pivot[row] : sum;
}
struct Whole { const uint32_t* starts; const uint32_t* rows; const float* parts; float* y; const float* pivot; uint32_t lanes, stage, mask, count; };
__global__ void whole(Whole a) {
  uint32_t t = blockIdx.x * blockDim.x + threadIdx.x, i = t / 8, lane = t % 8 * 2 + a.stage; if (i >= a.count || !(a.mask >> lane & 1)) return;
  float sum = 0; for (uint32_t k = a.starts[i]; k < a.starts[i + 1]; k++) sum += a.parts[size_t(k) * a.lanes + lane];
  uint32_t row = a.rows[i]; a.y[size_t(row) * a.lanes + lane] = a.pivot ? sum * a.pivot[row] : sum;
}

// ---- wide: a warp a slice, a thread an entry with every step of the stage; x and y are [row][L], the stage's steps side by side ----
// Short rows lie in slices of 32 rows, one a thread, as long as their longest; a long row's entries lie 32 beside each other in
// chunks of at most `tall` deep, whose sums a second launch adds up by row.
struct Slice { uint32_t from, row, deep; };   // row: into `order` for short rows, the chunk's own number for long ones
struct Wide { const Slice* slices; const uint32_t* order; const uint32_t* others; const float* values; const float4* x; float4* y; const float* pivot; float4* parts; uint32_t count; };
template <int Q> struct Lanes { float4 q[Q]; };
template <int Q> __device__ __forceinline__ void walk(const Wide& a, uint32_t from, uint32_t deep, int t, Lanes<Q>& s) {
  uint32_t k = 0;
  for (; k + 4 <= deep; k += 4) {
    float v[4]; uint32_t o[4]; Lanes<Q> x[4];
#pragma unroll
    for (int i = 0; i < 4; i++) { v[i] = a.values[from + (k + i) * 32 + t]; o[i] = a.others[from + (k + i) * 32 + t]; }
#pragma unroll
    for (int i = 0; i < 4; i++)
#pragma unroll
      for (int q = 0; q < Q; q++) x[i].q[q] = a.x[size_t(o[i]) * Q + q];
#pragma unroll
    for (int i = 0; i < 4; i++)
#pragma unroll
      for (int q = 0; q < Q; q++) { s.q[q].x = fmaf(v[i], x[i].q[q].x, s.q[q].x); s.q[q].y = fmaf(v[i], x[i].q[q].y, s.q[q].y); s.q[q].z = fmaf(v[i], x[i].q[q].z, s.q[q].z); s.q[q].w = fmaf(v[i], x[i].q[q].w, s.q[q].w); }
  }
  for (; k < deep; k++) {
    float v = a.values[from + k * 32 + t]; uint32_t o = a.others[from + k * 32 + t];
#pragma unroll
    for (int q = 0; q < Q; q++) { float4 x = a.x[size_t(o) * Q + q]; s.q[q].x = fmaf(v, x.x, s.q[q].x); s.q[q].y = fmaf(v, x.y, s.q[q].y); s.q[q].z = fmaf(v, x.z, s.q[q].z); s.q[q].w = fmaf(v, x.w, s.q[q].w); }
  }
}
template <int Q> __global__ void shorts(Wide a) {
  uint32_t w = blockIdx.x * (blockDim.x / 32) + threadIdx.x / 32; int t = threadIdx.x % 32;
  if (w >= a.count) return;
  Slice s = a.slices[w]; Lanes<Q> sum{}; walk<Q>(a, s.from, s.deep, t, sum);
  uint32_t row = a.order[s.row + t]; if (row == ~0u) return;
  float p = a.pivot ? a.pivot[row] : 1;
#pragma unroll
  for (int q = 0; q < Q; q++) a.y[size_t(row) * Q + q] = make_float4(sum.q[q].x * p, sum.q[q].y * p, sum.q[q].z * p, sum.q[q].w * p);
}
template <int Q> __global__ void longs(Wide a) {
  uint32_t w = blockIdx.x * (blockDim.x / 32) + threadIdx.x / 32; int t = threadIdx.x % 32;
  if (w >= a.count) return;
  Slice s = a.slices[w]; Lanes<Q> sum{}; walk<Q>(a, s.from, s.deep, t, sum);
#pragma unroll
  for (int q = 0; q < Q; q++) {
    float4 v = sum.q[q];
#pragma unroll
    for (int d = 16; d; d >>= 1) { v.x += __shfl_down_sync(~0u, v.x, d); v.y += __shfl_down_sync(~0u, v.y, d); v.z += __shfl_down_sync(~0u, v.z, d); v.w += __shfl_down_sync(~0u, v.w, d); }
    if (t == 0) a.parts[size_t(s.row) * Q + q] = v;
  }
}
struct Join { const uint32_t* starts; const uint32_t* rows; const float4* parts; float4* y; const float* pivot; uint32_t count; };
template <int Q> __global__ void join(Join a) {
  uint32_t i = blockIdx.x * blockDim.x + threadIdx.x; if (i >= a.count) return;
  Lanes<Q> s{}; uint32_t row = a.rows[i]; float p = a.pivot ? a.pivot[row] : 1;
  for (uint32_t k = a.starts[i]; k < a.starts[i + 1]; k++)
#pragma unroll
    for (int q = 0; q < Q; q++) { float4 v = a.parts[size_t(k) * Q + q]; s.q[q].x += v.x; s.q[q].y += v.y; s.q[q].z += v.z; s.q[q].w += v.w; }
#pragma unroll
  for (int q = 0; q < Q; q++) a.y[size_t(row) * Q + q] = make_float4(s.q[q].x * p, s.q[q].y * p, s.q[q].z * p, s.q[q].w * p);
}
__global__ void readAll(const float4* a, size_t n, float* out) {   // what the card can read: a sum of every byte
  float s = 0; for (size_t i = blockIdx.x * size_t(blockDim.x) + threadIdx.x; i < n; i += size_t(gridDim.x) * blockDim.x) { float4 v = a[i]; s += v.x + v.y + v.z + v.w; }
  if (s == 1.2345f) *out = s;
}

struct Rows { vector<uint32_t> starts, others; vector<float> values; };
struct Built { Wide shorts, longs; Join join; size_t bytes; };
static Built build(const Rows& r, uint32_t n, uint32_t split, uint32_t tall) {
  vector<uint32_t> order(n); std::iota(order.begin(), order.end(), 0u);
  auto len = [&](uint32_t row) { return r.starts[row + 1] - r.starts[row]; };
  auto cut = std::stable_partition(order.begin(), order.end(), [&](uint32_t row) { return len(row) <= split; });
  size_t few = cut - order.begin(); vector<uint32_t> far(cut, order.end()); order.resize(few);
  // Sorted by length within stretches of 4,096 rows, so that neighbours stay near.
  for (size_t at = 0; at < few; at += 4096) std::stable_sort(order.begin() + at, order.begin() + std::min(few, at + 4096), [&](uint32_t a, uint32_t b) { return len(a) > len(b); });
  while (order.size() % 32) order.push_back(~0u);
  vector<uint32_t> others; vector<float> values; vector<Slice> a, b; vector<uint32_t> starts{0}; uint32_t chunk = 0;
  for (size_t at = 0; at < order.size(); at += 32) {
    uint32_t deep = 0; for (int t = 0; t < 32; t++) if (order[at + t] != ~0u) deep = std::max(deep, len(order[at + t]));
    a.push_back({uint32_t(values.size()), uint32_t(at), deep});
    for (uint32_t k = 0; k < deep; k++) for (int t = 0; t < 32; t++) { uint32_t row = order[at + t]; bool in = row != ~0u && k < len(row); others.push_back(in ? r.others[r.starts[row] + k] : 0); values.push_back(in ? r.values[r.starts[row] + k] : 0); }
  }
  for (uint32_t row : far) {
    for (uint32_t from = r.starts[row]; from < r.starts[row + 1]; from += 32 * tall) {
      uint32_t to = std::min(r.starts[row + 1], from + 32 * tall), deep = (to - from + 31) / 32;
      b.push_back({uint32_t(values.size()), chunk++, deep});
      for (uint32_t k = 0; k < deep * 32; k++) { bool in = from + k < to; others.push_back(in ? r.others[from + k] : 0); values.push_back(in ? r.values[from + k] : 0); }
    }
    starts.push_back(chunk);
  }
  Built out{}; auto* o = up(others); auto* v = up(values); auto* parts = room<float4>(size_t(chunk + 1) * 2);
  out.shorts = {up(a), up(order), o, v, nullptr, nullptr, nullptr, parts, uint32_t(a.size())};
  out.longs = {up(b), nullptr, o, v, nullptr, nullptr, nullptr, parts, uint32_t(b.size())};
  out.join = {up(starts), up(far), parts, nullptr, nullptr, uint32_t(far.size())}; out.bytes = values.size() * 8;
  return out;
}
struct Split { Cut cut; Whole whole; uint32_t groups; };
static Split split(const Rows& r, uint32_t n, uint32_t lanes) {
  vector<uint32_t> cuts{0}, starts{0}, rows; vector<Piece> pieces; uint32_t parts = 0, inside = 0;
  for (uint32_t row = 0; row < n; row++) {
    size_t first = pieces.size();
    for (uint32_t k = r.starts[row]; k < r.starts[row + 1]; k += 64) pieces.push_back({k, std::min(r.starts[row + 1], k + 64), row, 0, 0});
    size_t count = pieces.size() - first; if (!count) continue;
    if (count <= 32) { pieces[first].count = count; if (inside + count > 32) { cuts.push_back(first); inside = 0; } inside += count; continue; }
    for (size_t at = first; at < pieces.size(); at += 32) {
      size_t own = std::min<size_t>(32, pieces.size() - at); for (size_t k = 0; k < own; k++) pieces[at + k].row = n + parts;
      pieces[at].count = own; parts++; if (inside) cuts.push_back(at); inside = own;
    }
    rows.push_back(row); starts.push_back(parts);
  }
  cuts.push_back(pieces.size()); float* room_ = room<float>(size_t(parts + 1) * lanes);
  return {{up(cuts), up(pieces), up(r.others), up(r.values), nullptr, nullptr, room_, nullptr, lanes, 0, 0, n}, {up(starts), up(rows), room_, nullptr, nullptr, lanes, 0, 0, uint32_t(rows.size())}, uint32_t(cuts.size() - 1)};
}
static double timed(int repeats, const std::function<void()>& body) {
  cudaEvent_t a, b; CHECK(cudaEventCreate(&a)); CHECK(cudaEventCreate(&b)); vector<double> us;
  for (int i = 0; i < repeats + 2; i++) { CHECK(cudaEventRecord(a)); body(); CHECK(cudaEventRecord(b)); CHECK(cudaEventSynchronize(b)); float ms; CHECK(cudaEventElapsedTime(&ms, a, b)); if (i > 1) us.push_back(ms * 1e3); }
  CHECK(cudaGetLastError()); std::sort(us.begin(), us.end()); return us[us.size() / 2];
}

int main(int argc, char** argv) {
  std::string d = argv[1]; d += "/"; int repeats = argc > 2 ? atoi(argv[2]) : 20;
  Sizes z = file<Sizes>(d + "sizes")[0]; auto groups = file<uint32_t>(d + "groups"); auto pivots = file<float>(d + "held_pivot"); auto right = file<float>(d + "right"); auto held = file<uint32_t>(d + "held");
  float* pivot = up(pivots); float* x = up(right); size_t plane = size_t(z.rows) * z.lanes; float* mid = room<float>(plane); float* out = room<float>(plane);
  vector<uint32_t> cut[2]; vector<Piece> pieces[2]; vector<uint16_t> others[2]; vector<float> values[2]; const char* way[2] = {"down", "up"}; Today t0[2];
  for (int u = 0; u < 2; u++) { std::string w = d + way[u]; cut[u] = file<uint32_t>(w + "_groups"); pieces[u] = file<Piece>(w + "_pieces"); others[u] = file<uint16_t>(w + "_others"); values[u] = file<float>(w + "_values"); t0[u] = {up(cut[u]), up(pieces[u]), up(others[u]), up(values[u]), nullptr, nullptr, nullptr, z.lanes, 0, 0, 0}; }
  cudaDeviceProp prop; CHECK(cudaGetDeviceProperties(&prop, 0));
  float* sink = room<float>(1); size_t all = values[0].size() / 4; const float4* v4 = (const float4*)t0[0].values;
  double us = timed(repeats, [&] { readAll<<<prop.multiProcessorCount * 8, 256>>>(v4, all, sink); });
  double peak = all * 16 / us * 1e-3;
  printf("%s, %d processors; reads %.0f GB/s; %u unknowns, %u steps of %u, inverses in use %x\n", prop.name, prop.multiProcessorCount, peak, z.n, z.live, z.lanes, z.in_use);
  double sum[16] = {}, bytes = 0; const int forms = 8;
  for (uint32_t i = 0; i < z.count; i++) if (z.in_use >> i & 1) {
    Built made[2][3]; Split parted[2]; size_t entries = 0; const uint32_t talls[3] = {4, 16, 64};
    for (int u = 0; u < 2; u++) {
      Rows r; r.starts.assign(z.n + 1, 0); uint32_t p0 = cut[u][groups[i * 2 + u]], p1 = cut[u][groups[i * 2 + 2 + u]];
      for (uint32_t p = p0; p < p1; p++) { const Piece& q = pieces[u][p]; r.starts[q.row + 1] += q.to - q.from; for (uint32_t k = q.from; k < q.to; k++) { r.others.push_back(uint32_t(q.upper) << 16 | others[u][k]); r.values.push_back(values[u][k]); } }
      for (uint32_t row = 0; row < z.n; row++) r.starts[row + 1] += r.starts[row];
      entries += r.values.size(); parted[u] = split(r, z.n, z.lanes); for (int k = 0; k < 3; k++) made[u][k] = build(r, z.n, 64, talls[k]);
    }
    for (uint32_t stage = 0; stage < 2; stage++) {
      uint32_t mask = 0, lanes = 0; for (uint32_t k = stage; k < z.live; k += 2) if (held[k] == i) mask |= 1u << k, lanes++;
      if (!mask) continue;
      bytes += entries * 6.0; double form[16] = {}; int at = 0;
      auto old = [&](auto kernel, int u) { Today a = t0[u]; a.x = u ? mid : x; a.y = u ? out : mid; a.pivot = u ? nullptr : pivot + size_t(i) * z.n; a.stage = stage; a.mask = mask; a.first = groups[i * 2 + u]; kernel(a, groups[i * 2 + 2 + u] - groups[i * 2 + u]); };
      double one[2], ahead[2];
      for (int u = 0; u < 2; u++) one[u] = timed(repeats, [&] { old([](Today a, uint32_t g) { today<1><<<g, 256>>>(a); }, u); });
      auto want = down(out, plane);
      for (int u = 0; u < 2; u++) ahead[u] = timed(repeats, [&] { old([](Today a, uint32_t g) { today<8><<<g, 256>>>(a); }, u); });
      double now[2]; float astray = 0;
      for (int u = 0; u < 2; u++) {
        Cut c = parted[u].cut; Whole w = parted[u].whole; c.x = u ? mid : x; c.y = w.y = u ? out : mid; c.pivot = w.pivot = u ? nullptr : pivot + size_t(i) * z.n; c.stage = w.stage = stage; c.mask = w.mask = mask;
        now[u] = timed(repeats, [&] { inParts<<<parted[u].groups, 256>>>(c); if (w.count) whole<<<(w.count + 31) / 32, 256>>>(w); });
      }
      { auto got = down(out, plane); for (size_t k = 0; k < plane; k++) astray = std::max(astray, std::fabs(got[k] - want[k])); }
      printf("inverse %u stage %u, long rows cut: down %.0f, up %.0f us; farthest from the old form %.1e\n", i, stage, now[0], now[1], astray); sum[8] += now[0] + now[1];
      form[at++] = one[0]; form[at++] = one[1]; form[at++] = ahead[0]; form[at++] = ahead[1];
      // The stage's steps side by side, eight wide.
      auto pack = [&](const vector<float>& v) { vector<float> w(size_t(z.n) * 8); for (size_t row = 0; row < z.n; row++) for (uint32_t k = stage; k < z.lanes; k += 2) w[row * 8 + k / 2] = v[row * z.lanes + k]; return w; };
      float4* px = (float4*)up(pack(right)); float4* pm = room<float4>(size_t(z.n) * 2); float4* po = room<float4>(size_t(z.n) * 2); float far = 0, most = 0;
      for (int k = 0; k < 3; k++) for (int u = 0; u < 2; u++) {
        Built b = made[u][k]; b.shorts.x = b.longs.x = u ? pm : px; b.shorts.y = b.join.y = u ? po : pm; b.shorts.pivot = b.join.pivot = u ? nullptr : pivot + size_t(i) * z.n;
        double both = timed(repeats, [&] { shorts<2><<<(b.shorts.count + 3) / 4, 128>>>(b.shorts); if (b.longs.count) { longs<2><<<(b.longs.count + 3) / 4, 128>>>(b.longs); join<2><<<(b.join.count + 127) / 128, 128>>>(b.join); } });
        form[at + (k == 0 ? 0 : 0)] += 0; form[4 + k] += both; if (k == 1) form[7 + 0] += double(b.bytes);
      }
      auto got = down((float*)po, size_t(z.n) * 8), wanted = pack(want);
      for (size_t row = 0; row < z.n; row++) for (uint32_t k = stage; k < z.live; k += 2) if (mask >> k & 1) { size_t c = row * 8 + k / 2; far = std::max(far, std::fabs(got[c] - wanted[c])); most = std::max(most, std::fabs(wanted[c])); }
      printf("inverse %u stage %u, %u steps, %zu entries: today down %.0f, up %.0f us; eight loads ahead %.0f, %.0f; wide, chunks of 4, 16, 64 deep: %.0f, %.0f, %.0f (%.1f MB for %.1f); farthest %.1e of %.1e\n", i, stage, lanes, entries, form[0], form[1], form[2], form[3], form[4], form[5], form[6], form[7] * 1e-6, entries * 6e-6, far, most);
      for (int k = 0; k < forms; k++) sum[k] += form[k];
      cudaFree(px); cudaFree(pm); cudaFree(po);
    }
    for (int u = 0; u < 2; u++) for (int k = 0; k < 3; k++) { cudaFree((void*)made[u][k].shorts.others); cudaFree((void*)made[u][k].shorts.values); }
  }
  printf("an application's held products: LONG ROWS CUT %.0f us; before %.0f us (down %.0f, up %.0f); ahead %.0f; wide %.0f, %.0f, %.0f; its bytes at %.0f GB/s: %.0f us\n", sum[8], sum[0] + sum[1], sum[0], sum[1], sum[2] + sum[3], sum[4], sum[5], sum[6], peak, bytes / peak * 1e-3);
}
