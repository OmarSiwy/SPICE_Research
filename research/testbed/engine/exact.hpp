// The exact factor of a timed program: the core's own (campaign/combined/exact, loaded at run time from $TESTBED_EXACT or
// <data>/build/libexact.so), or the testbed's fronts and plain LU where the library is not there.
#pragma once
#include "counts.hpp"
#include "fronts.hpp"
#include "linear.hpp"
#include <chrono>
#include <dlfcn.h>
#include <memory>
#include <string>

struct ExactFactor {
    virtual ~ExactFactor() = default;
    virtual bool factor(const double* values) = 0;
    virtual void solve(double* y) = 0;
    std::string name;
    double products = 0, entries = 0;       // of a factor and of L + U; for the lanes: vector operations
};

struct CoreFactor : ExactFactor {
    struct Library {
        void* (*make)(unsigned, const unsigned*, const unsigned*, int, double*) = nullptr;
        bool (*factor)(void*, const double*) = nullptr;
        void (*solve)(void*, double*) = nullptr;
        bool (*order)(unsigned, const unsigned*, const unsigned*, unsigned*) = nullptr;    // the core's nested dissection
        static const Library& at(const std::string& data) {
            static Library l = [&] {
                Library found;
                const char* set = std::getenv("TESTBED_EXACT");
                if (void* file = dlopen(set ? set : (data + "/build/libexact.so").c_str(), RTLD_NOW | RTLD_LOCAL)) {
                    found.make = (decltype(found.make))dlsym(file, "exact_new");
                    found.factor = (decltype(found.factor))dlsym(file, "exact_factor");
                    found.solve = (decltype(found.solve))dlsym(file, "exact_solve");
                    found.order = (decltype(found.order))dlsym(file, "exact_order");
                }
                return found;
            }();
            return l;
        }
    };
    const Library& library;
    void* self = nullptr;
    // kind 0: the thin factor in lanes; 1: columns and tiles.
    CoreFactor(const Library& l, const Rows& rows, int kind) : library(l) {
        double counts[5];
        self = l.make(rows.n, (const unsigned*)rows.start.data(), (const unsigned*)rows.column.data(), kind, counts);
        name = kind ? counts[4] ? "tiles, dissection" : "tiles, minimum degree" : "lanes";
        products = counts[0]; entries = counts[1];
    }
    bool factor(const double* values) override { return library.factor(self, values); }
    void solve(double* y) override { library.solve(self, y); }
};

struct FrontFactor : ExactFactor {
    FrontPlan plan;
    Fronts<double> fronts;
    explicit FrontFactor(const Rows& rows) { plan.build(rows, least_degree(rows)); name = "fronts"; products = plan.exact_pairs; entries = plan.stored; }
    bool factor(const double* values) override { return fronts.factor(plan, values); }
    void solve(double* y) override { fronts.solve<1>(y); }
};

struct PlainFactor : ExactFactor {
    StaticLU lu;
    Counts count;
    Vec held, y_, given;
    size_t entries_;
    explicit PlainFactor(const Rows& rows) : entries_(rows.column.size()) { lu.analyse(rows, count); name = "plain LU"; products = lu.targets.size(); entries = lu.entries(); }
    bool factor(const double* values) override { given.assign(values, values + entries_); return lu.factor(given, held, count); }
    void solve(double* y) override { y_.assign(y, y + lu.n); lu.solve({}, held, y_, count); std::copy(y_.begin(), y_.end(), y); }
};

// Of the kinds that suit the pattern the one that factors and solves this matrix soonest, tried twice each. `only`: "" or a
// name's first word.
inline std::unique_ptr<ExactFactor> best_exact(const Rows& rows, const double* values, const std::string& data, const std::string& only, double* seconds = nullptr) {
    std::vector<std::unique_ptr<ExactFactor>> kinds;
    const CoreFactor::Library& core = CoreFactor::Library::at(data);
    const auto wanted = [&](const char* word) { return only.empty() || only == word; };
    if (core.make && wanted("tiles")) kinds.push_back(std::make_unique<CoreFactor>(core, rows, 1));
    // Rows alike enough to run in lanes are found only where the factor is thin: nothing is planned for a thick one.
    if (core.make && wanted("lanes") && (kinds.empty() || kinds[0]->products < 200. * rows.n)) kinds.push_back(std::make_unique<CoreFactor>(core, rows, 0));
    for (size_t k = kinds.size(); k-- > 0;) if (!static_cast<CoreFactor*>(kinds[k].get())->self) kinds.erase(kinds.begin() + k);
    if (only == "fronts" || (kinds.empty() && only != "plain")) kinds.push_back(std::make_unique<FrontFactor>(rows));
    if (only == "plain" || (kinds.empty() || (!core.make && kinds.back()->products < 200. * rows.n))) kinds.push_back(std::make_unique<PlainFactor>(rows));
    size_t best = 0;
    double least = 1e300;
    for (size_t k = 0; k < kinds.size(); k++) for (int r = 0; r < 3; r++) {
        std::vector<double> y(rows.n, 1.0);
        const auto from = std::chrono::steady_clock::now();
        const bool good = kinds[k]->factor(values);
        kinds[k]->solve(y.data());
        const double spent = std::chrono::duration<double>(std::chrono::steady_clock::now() - from).count();
        if (good && spent < least) { least = spent; best = k; }
    }
    if (seconds) *seconds = least;
    return std::move(kinds[best]);
}
