// Sums pulled by their owner: every slot has a list of terms, places in an array that the devices filled. Slots with equally
// many terms are taken eight at a time, their terms side by side (campaign/machine/assemble_loop.cpp). A slot's sum does not depend
// on the slots it is taken with: lists of `by_eights` terms and more are always summed alone.
#pragma once
#include "parts.hpp"
#include <immintrin.h>

// Loaded one by one: against gathers level on Intel and 1.1 to 1.3 times sooner on AMD (campaign/combined/variants.py, f85e980).
struct Eight {
#ifdef __AVX512F__
    __m512d v;
    static Eight zero() { return {_mm512_setzero_pd()}; }
    static Eight take(const double* x, const int* i) { return {_mm512_insertf64x4(_mm512_castpd256_pd512(_mm256_set_pd(x[i[3]], x[i[2]], x[i[1]], x[i[0]])), _mm256_set_pd(x[i[7]], x[i[6]], x[i[5]], x[i[4]]), 1)}; }
    static Eight take(const float* x, const int* i) { return {_mm512_cvtps_pd(_mm256_set_ps(x[i[7]], x[i[6]], x[i[5]], x[i[4]], x[i[3]], x[i[2]], x[i[1]], x[i[0]]))}; }
    void add(const Eight& o) { v = _mm512_add_pd(v, o.v); }
    void less(const Eight& a, const Eight& b) { v = _mm512_fnmadd_pd(a.v, b.v, v); }
    void times(const Eight& a) { v = _mm512_mul_pd(v, a.v); }
    void store(double* to) const { _mm512_storeu_pd(to, v); }
#else
    __m256d v[2];
    static Eight zero() { return {{_mm256_setzero_pd(), _mm256_setzero_pd()}}; }
    static Eight take(const double* x, const int* i) { return {{_mm256_set_pd(x[i[3]], x[i[2]], x[i[1]], x[i[0]]), _mm256_set_pd(x[i[7]], x[i[6]], x[i[5]], x[i[4]])}}; }
    static Eight take(const float* x, const int* i) { return {{_mm256_cvtps_pd(_mm_set_ps(x[i[3]], x[i[2]], x[i[1]], x[i[0]])), _mm256_cvtps_pd(_mm_set_ps(x[i[7]], x[i[6]], x[i[5]], x[i[4]]))}}; }
    void add(const Eight& o) { v[0] = _mm256_add_pd(v[0], o.v[0]); v[1] = _mm256_add_pd(v[1], o.v[1]); }
    void less(const Eight& a, const Eight& b) { for (int k = 0; k < 2; k++) v[k] = _mm256_fnmadd_pd(a.v[k], b.v[k], v[k]); }
    void times(const Eight& a) { for (int k = 0; k < 2; k++) v[k] = _mm256_mul_pd(v[k], a.v[k]); }
    void store(double* to) const { _mm256_storeu_pd(to, v[0]); _mm256_storeu_pd(to + 4, v[1]); }
#endif
};

const int by_eights = 16;

// One long or lone list.
template <class T> double sum_of(const T* stage, const int* term, int count) {
    double all = 0;
    int j = 0;
    if (count >= by_eights) {
        Eight u = Eight::zero();
        for (; j + 8 <= count; j += 8) u.add(Eight::take(stage, term + j));
        double part[8];
        u.store(part);
        for (double v : part) all += v;
    }
    for (; j < count; j++) all += stage[term[j]];
    return all;
}

struct Pulls {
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
            Group g{terms, (int)i, terms < by_eights ? int(j - i) / 8 : 0, (int)j, term.size()};
            for (int v = 0; v < g.wide; v++) for (int t = 0; t < terms; t++) for (int l = 0; l < 8; l++) term.push_back(lists[order[i + 8 * v + l]][t]);
            for (size_t k = i + 8 * g.wide; k < j; k++) term.insert(term.end(), lists[order[k]].begin(), lists[order[k]].end());
            groups.push_back(g);
            i = j;
        }
        for (int k : order) slot.push_back(slots[k]);
    }
    // put(slot, sum) for every slot.
    template <class T, class Put> void run(const T* stage, Put&& put) const {
        for (const Group& g : groups) {
            const int *t = term.data() + g.at, *s = &slot[g.first];
            for (int v = 0; v < g.wide; v++, s += 8) {
                Eight u = Eight::zero();
                for (int j = 0; j < g.terms; j++, t += 8) u.add(Eight::take(stage, t));
                double sum[8];
                u.store(sum);
                for (int l = 0; l < 8; l++) put(s[l], sum[l]);
            }
            for (int k = g.first + 8 * g.wide; k < g.end; k++, s++, t += g.terms) put(*s, sum_of(stage, t, g.terms));
        }
    }
};
