// One application's launches (14 then, 11 now), a hundred times: queued one by one, as a graph of 14, as a graph of 140; and with a copy to the host and a wait each.
#include <cuda_runtime.h>
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <vector>
#define ok(e) do { if (cudaError_t c_ = (e)) { std::printf("%s: %s\n", #e, cudaGetErrorString(c_)); std::exit(1); } } while (0)
static double now() { return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
__global__ void work(double* x, const double* y, int n) { const int i = blockIdx.x * 256 + threadIdx.x; if (i < n) x[i] = .5 * y[i] + 1; }
int main() {
    ok(cudaSetDeviceFlags(cudaDeviceScheduleSpin)); cudaStream_t s; ok(cudaStreamCreate(&s)); double *a, *b, *near; ok(cudaMalloc(&a, 8 << 20)); ok(cudaMalloc(&b, 8 << 20)); ok(cudaHostAlloc(&near, 4096, 0));
    for (int n : {1, 49092, 167104}) {
        auto one = [&](int k) { work<<<(n + 255) / 256, 256, 0, s>>>(k % 2 ? a : b, k % 2 ? b : a, n); };
        auto graph = [&](int many, bool copy) { cudaGraph_t g; cudaGraphExec_t e; ok(cudaStreamBeginCapture(s, cudaStreamCaptureModeGlobal)); for (int k = 0; k < many; k++) one(k); if (copy) ok(cudaMemcpyAsync(near, a, 4096, cudaMemcpyDeviceToHost, s)); ok(cudaStreamEndCapture(s, &g)); ok(cudaGraphInstantiate(&e, g, nullptr, nullptr, 0)); ok(cudaGraphUpload(e, s)); return e; };
        auto time = [&](auto body) { std::vector<double> t, h; for (int r = 0; r < 25; r++) { ok(cudaStreamSynchronize(s)); const double b0 = now(); body(); const double q = now() - b0; ok(cudaStreamSynchronize(s)); t.push_back(now() - b0); h.push_back(q); } std::sort(t.begin(), t.end()); std::sort(h.begin(), h.end()); return std::pair<double, double>{t[12], h[12]}; };
        cudaGraphExec_t g14 = graph(14, false), g140 = graph(140, false), c14 = graph(14, true);
        auto q = time([&] { for (int k = 0; k < 1400; k++) one(k); }); auto g = time([&] { for (int k = 0; k < 100; k++) ok(cudaGraphLaunch(g14, s)); }); auto G = time([&] { for (int k = 0; k < 10; k++) ok(cudaGraphLaunch(g140, s)); });
        auto cq = time([&] { for (int k = 0; k < 100; k++) { for (int j = 0; j < 14; j++) one(j); ok(cudaMemcpyAsync(near, a, 4096, cudaMemcpyDeviceToHost, s)); ok(cudaStreamSynchronize(s)); } });
        auto cg = time([&] { for (int k = 0; k < 100; k++) { ok(cudaGraphLaunch(c14, s)); ok(cudaStreamSynchronize(s)); } });
        std::printf("n %6d: a launch queued %.2f us (host %.2f), in a graph of 14 %.2f (%.2f), of 140 %.2f (%.2f); an application of 14 with copy and wait: queued %.1f us, graph %.1f us\n", n, q.first / 1400, q.second / 1400, g.first / 1400, g.second / 1400, G.first / 1400, G.second / 1400, cq.first / 100, cg.first / 100);
    }
}
