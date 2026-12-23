// Sums pulled by their owner: every slot has a list of terms, places in an array that the devices filled. Slots with equally
// many terms are taken eight at a time, their terms side by side (campaign/machine/assemble_loop.cpp).
#pragma once
#include "parts.hpp"
#include <immintrin.h>

struct Eight {
#ifdef __AVX512F__
    __m512d v;
    static Eight zero() { return {_mm512_setzero_pd()}; }
    static Eight gather(const double* x, const int* i) { return {_mm512_i32gather_pd(_mm256_loadu_si256((const __m256i*)i), x, 8)}; }
    static Eight gather(const float* x, const int* i) { return {_mm512_cvtps_pd(_mm256_i32gather_ps(x, _mm256_loadu_si256((const __m256i*)i), 4))}; }
    void add(const Eight& o) { v = _mm512_add_pd(v, o.v); }
    void store(double* to) const { _mm512_storeu_pd(to, v); }
#else
    __m256d v[2];
    static Eight zero() { return {{_mm256_setzero_pd(), _mm256_setzero_pd()}}; }
    static Eight gather(const double* x, const int* i) { return {{_mm256_i32gather_pd(x, _mm_loadu_si128((const __m128i*)i), 8), _mm256_i32gather_pd(x, _mm_loadu_si128((const __m128i*)(i + 4)), 8)}}; }
    static Eight gather(const float* x, const int* i) { const __m256 all = _mm256_i32gather_ps(x, _mm256_loadu_si256((const __m256i*)i), 4); return {{_mm256_cvtps_pd(_mm256_castps256_ps128(all)), _mm256_cvtps_pd(_mm256_extractf128_ps(all, 1))}}; }
    void add(const Eight& o) { v[0] = _mm256_add_pd(v[0], o.v[0]); v[1] = _mm256_add_pd(v[1], o.v[1]); }
    void store(double* to) const { _mm256_storeu_pd(to, v[0]); _mm256_storeu_pd(to + 4, v[1]); }
#endif
};

// One long or lone list.
template <class T> double sum_of(const T* stage, const int* term, int count) {
    double all = 0;
    int j = 0;
    if (count >= 16) {
        Eight u = Eight::zero();
        for (; j + 8 <= count; j += 8) u.add(Eight::gather(stage, term + j));
        double part[8];
        u.store(part);
        for (double v : part) all += v;
    }
    for (; j < count; j++) all += stage[term[j]];
    return all;
}

// The same loads one by one: a gather is not sooner on every processor.
struct Loads {
    static Eight take(const double* x, const int* i) {
        const __m256d low = _mm256_set_pd(x[i[3]], x[i[2]], x[i[1]], x[i[0]]), high = _mm256_set_pd(x[i[7]], x[i[6]], x[i[5]], x[i[4]]);
#ifdef __AVX512F__
        return {_mm512_insertf64x4(_mm512_castpd256_pd512(low), high, 1)};
#else
        return {{low, high}};
#endif
    }
    static Eight take(const float* x, const int* i) {
        const __m128 low = _mm_set_ps(x[i[3]], x[i[2]], x[i[1]], x[i[0]]), high = _mm_set_ps(x[i[7]], x[i[6]], x[i[5]], x[i[4]]);
#ifdef __AVX512F__
        return {_mm512_cvtps_pd(_mm256_set_m128(high, low))};
#else
        return {{_mm256_cvtps_pd(low), _mm256_cvtps_pd(high)}};
#endif
    }
};
struct Gathers { template <class T> static Eight take(const T* x, const int* i) { return Eight::gather(x, i); } };

struct Pulls {
    bool loads = false;
    struct Group { int terms, first, wide, end; size_t at; };       // slots first .. first + 8 wide by eights, the rest alone
    std::vector<Group> groups;
    Ints slot, term;
    // `lists[k]`: the terms of slot `slots[k]`.
    void build(const Ints& slots, const std::vector<Ints>& lists) {
        Ints order(slots.size());
        std::iota(order.begin(), order.end(), 0);
        std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return lists[a].size() < lists[b].size(); });
        for (size_t i = 0; i < order.size();) {
            size_t j = i;
            const int terms = lists[order[i]].size();
            while (j < order.size() && (int)lists[order[j]].size() == terms) j++;
            Group g{terms, (int)i, int(j - i) / 8, (int)j, term.size()};
            for (int v = 0; v < g.wide; v++) for (int t = 0; t < terms; t++) for (int l = 0; l < 8; l++) term.push_back(lists[order[i + 8 * v + l]][t]);
            for (size_t k = i + 8 * g.wide; k < j; k++) term.insert(term.end(), lists[order[k]].begin(), lists[order[k]].end());
            groups.push_back(g);
            i = j;
        }
        for (int k : order) slot.push_back(slots[k]);
    }
    // put(slot, sum) for every slot.
    template <class T, class Put> void run(const T* stage, Put&& put) const { loads ? pull<Loads>(stage, put) : pull<Gathers>(stage, put); }
    template <class Way, class T, class Put> void pull(const T* stage, Put&& put) const {
        for (const Group& g : groups) {
            const int *t = term.data() + g.at, *s = &slot[g.first];
            for (int v = 0; v < g.wide; v++, s += 8) {
                Eight u = Eight::zero();
                for (int j = 0; j < g.terms; j++, t += 8) u.add(Way::take(stage, t));
                double sum[8];
                u.store(sum);
                for (int l = 0; l < 8; l++) put(s[l], sum[l]);
            }
            for (int k = g.first + 8 * g.wide; k < g.end; k++, s++, t += g.terms) put(*s, sum_of(stage, t, g.terms));
        }
    }
};
