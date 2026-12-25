// The launches of one recorded round, each alone.
//   replay <dump folder> <repeats> <image.ptx>...        fewer processors: under MPS with CUDA_MPS_ACTIVE_THREAD_PERCENTAGE (replay.sh)
// In: `trial=dump:<round>`'s columns and launches (trial.diff), the kernels' images (`zig build images`). Out: a line a launch,
// kernel, numbers, groups, processors, median and least microseconds. Every launch runs in its order first, so each finds the inputs it had.
#include <cuda.h>
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>
using std::vector;
#define CHECK(x) do { CUresult e_ = (x); if (e_) { const char* s_; cuGetErrorString(e_, &s_); printf("%s:%d %s\n", __FILE__, __LINE__, s_); exit(1); } } while (0)
static vector<char> file(const std::string& path) { std::ifstream in(path, std::ios::binary | std::ios::ate); if (!in) { printf("no %s\n", path.c_str()); exit(1); } vector<char> v(in.tellg()); in.seekg(0); in.read(v.data(), v.size()); return v; }
struct Launch { std::string name; uint32_t groups, size; vector<char> args; CUfunction f; std::string tag; };
static const char* census = R"(.version 6.3
.target sm_75
.address_size 64
.visible .entry census(.param .u64 here) {
  .reg .b64 %h, %o; .reg .b32 %s, %v;
  ld.param.u64 %h, [here]; mov.u32 %s, %smid; mul.wide.u32 %o, %s, 4; add.u64 %h, %h, %o; mov.u32 %v, 1; st.global.u32 [%h], %v;
  ret;
})";
int main(int argc, char** argv) {
  std::string d = std::string(argv[1]) + "/"; int repeats = atoi(argv[2]);
  CUdevice dev; CUcontext ctx; CHECK(cuInit(0)); CHECK(cuDeviceGet(&dev, 0)); CHECK(cuDevicePrimaryCtxRetain(&ctx, dev)); CHECK(cuCtxSetCurrent(ctx));
  char name[80]; cuDeviceGetName(name, 80, dev);
  auto table = file(d + "columns"); size_t count = table.size() / 24; const uint64_t* col = (const uint64_t*)table.data(); vector<CUdeviceptr> at(count); size_t all = 0;
  for (size_t k = 0; k < count; k++) { size_t bytes = std::max<size_t>(col[k * 3 + 1], 16); CHECK(cuMemAlloc(&at[k], bytes)); CHECK(cuMemsetD8(at[k], 0, bytes)); auto v = file(d + "column" + std::to_string(k)); if (v.size()) CHECK(cuMemcpyHtoD(at[k], v.data(), v.size())); all += bytes; }
  vector<CUmodule> mods; for (int k = 3; k < argc; k++) { auto v = file(argv[k]); v.push_back(0); CUmodule m; CHECK(cuModuleLoadData(&m, v.data())); mods.push_back(m); }
  // How many processors this process has: which ones a wide launch ran on.
  CUmodule cm; CUfunction count_; CHECK(cuModuleLoadData(&cm, census)); CHECK(cuModuleGetFunction(&count_, cm, "census")); CUdeviceptr here; CHECK(cuMemAlloc(&here, 4096)); CHECK(cuMemsetD8(here, 0, 4096));
  for (int i = 0; i < 20; i++) { void* args[] = {&here}; CHECK(cuLaunchKernel(count_, 4096, 1, 1, 256, 1, 1, 0, nullptr, args, nullptr)); }
  uint32_t seen[1024]; CHECK(cuCtxSynchronize()); CHECK(cuMemcpyDtoH(seen, here, 4096)); int cores = 0; for (uint32_t v : seen) cores += v;
  auto raw = file(d + "launches"); vector<Launch> launches;
  for (size_t p = 0; p < raw.size();) {
    Launch l; l.name = raw.data() + p; uint32_t h[3]; memcpy(h, raw.data() + p + 36, 12); l.groups = h[0]; l.size = h[1]; l.args.assign(raw.begin() + p + 48, raw.begin() + p + 48 + h[2]); p += 48 + h[2];
    for (size_t w = 0; w + 8 <= l.args.size(); w += 8) { uint64_t v; memcpy(&v, l.args.data() + w, 8); for (size_t k = 0; k < count; k++) if (v >= col[k * 3] && v < col[k * 3] + col[k * 3 + 1]) { v = at[k] + (v - col[k * 3]); memcpy(l.args.data() + w, &v, 8); break; } }
    uint32_t t[4] = {}; if (l.name.rfind("window_", 0) == 0) { memcpy(t, l.args.data() + l.args.size() - 16, 16); l.tag = std::to_string(t[0]) + " stage " + std::to_string(t[1]) + " held " + std::to_string(t[2]); }
    bool found = false; for (auto m : mods) found = found || cuModuleGetFunction(&l.f, m, l.name.c_str()) == CUDA_SUCCESS; if (!found) { printf("no kernel %s\n", l.name.c_str()); return 1; }
    launches.push_back(l);
  }
  CUstream work; CHECK(cuStreamCreate(&work, 0));
  auto run = [&](Launch& l) { size_t bytes = l.args.size(); void* extra[] = {CU_LAUNCH_PARAM_BUFFER_POINTER, l.args.data(), CU_LAUNCH_PARAM_BUFFER_SIZE, &bytes, CU_LAUNCH_PARAM_END}; CHECK(cuLaunchKernel(l.f, l.groups, 1, 1, l.size, 1, 1, 0, work, nullptr, extra)); };
  for (auto& l : launches) run(l);
  CHECK(cuStreamSynchronize(work)); CUevent a, b; CHECK(cuEventCreate(&a, 0)); CHECK(cuEventCreate(&b, 0));
  printf("# %s, %d processors, %zu launches, %.2f GB\n", name, cores, launches.size(), all * 1e-9);
  for (auto& l : launches) {
    vector<double> t;
    for (int r = 0; r < repeats + 1; r++) { CHECK(cuEventRecord(a, work)); run(l); CHECK(cuEventRecord(b, work)); CHECK(cuEventSynchronize(b)); float ms; CHECK(cuEventElapsedTime(&ms, a, b)); if (r) t.push_back(ms * 1e3); }
    std::sort(t.begin(), t.end());
    printf("%s,%s,%u,%d,%.1f,%.1f\n", l.name.c_str(), l.tag.c_str(), l.groups, cores, t[t.size() / 2], t[0]);
  }
}
