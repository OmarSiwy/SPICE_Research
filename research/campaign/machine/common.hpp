// What the timed loops of this folder share: a clock, aligned memory with or without huge pages, medians, a table.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <sys/mman.h>
#include <vector>
#include <x86intrin.h>

inline double now_ns() { return std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

enum class Pages { small, huge };
// Zeroed memory `offset` bytes past a 2 MiB boundary; huge pages only where asked for. Never freed: a program of one table.
template <class T> T* make(size_t count, Pages pages = Pages::small, size_t offset = 0) {
    const size_t bytes = (count * sizeof(T) + offset + (4u << 20) - 1) >> 21 << 21;
    char* p = (char*)std::aligned_alloc(2u << 20, bytes);
    madvise(p, bytes, pages == Pages::huge ? MADV_HUGEPAGE : MADV_NOHUGEPAGE);
    std::memset(p, 0, bytes);
    return (T*)(p + offset);
}
inline long huge_kilobytes() {                              // what the kernel really gave
    FILE* f = std::fopen("/proc/self/smaps_rollup", "r");
    char line[256];
    long kb = 0;
    while (f && std::fgets(line, sizeof line, f)) std::sscanf(line, "AnonHugePages: %ld", &kb);
    if (f) std::fclose(f);
    return kb;
}
inline double median(std::vector<double> v) { std::sort(v.begin(), v.end()); return v[v.size() / 2]; }
struct Random { uint64_t s = 88172645463325252ull; uint64_t operator()() { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s; } double unit() { return ((*this)() >> 11) * 0x1p-53; } };

// Variants of one job, timed in turn so that drift hits all alike: median ns a unit, and the ratio to the first, paired by round.
struct Table {
    std::vector<std::string> names;
    std::vector<std::vector<double>> ns;
    size_t at = 0;
    void add(const std::string& name, double value) {
        size_t j = std::find(names.begin(), names.end(), name) - names.begin();
        if (j == names.size()) { names.push_back(name); ns.emplace_back(); }
        ns[j].push_back(value);
    }
    void print(const char* title) const {
        std::printf("%s\n", title);
        for (size_t j = 0; j < names.size(); j++) {
            std::vector<double> ratio;
            for (size_t r = 0; r < ns[j].size(); r++) ratio.push_back(ns[j][r] / ns[0][r]);
            std::sort(ratio.begin(), ratio.end());
            std::printf("  %-44s %9.2f   x%.3f [%.3f, %.3f]\n", names[j].c_str(), median(ns[j]), median(ratio), ratio[ratio.size() / 5], ratio[ratio.size() - 1 - ratio.size() / 5]);
        }
        std::fflush(stdout);
    }
};
