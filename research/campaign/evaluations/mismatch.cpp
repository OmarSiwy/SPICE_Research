// Circuits under device mismatch, for estimators.py: real BSIM4, every sample its own parameters.
// Mismatch of a transistor is a shift of its gate voltage (threshold) and a factor on its currents, so a sample needs
// no card of its own, and both derivatives are known from the evaluation itself: -df/dvg and f.
//
//   ota(units, n, p, passes, out)   offset of a five-transistor amplifier as a follower; every transistor is `units` in
//                                   parallel: 10 x units parameters. passes=0: Newton to the end; k > 0: k chord passes on
//                                   the nominal factor from the nominal point; k < 0: from where the linear model puts it
//   sram(n, p, out)                 6 transistors, 12 parameters: out[2 n], margin of a write and of a read, in volts
//   ring(n, p, out, d_out)          period of a five-stage ring, 20 parameters; d_out (or null): the 20 derivatives of the
//                                   period, moved along the run by one solve a parameter and step on the step's own matrix
// Parameters are in units of volts and of relative current: p[sample][2 device + {0, 1}]. `evaluations()` counts devices.
#include "../../testbed/engine/device.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>

namespace {

const std::string n_type = " parameters type=1.0 toxe=1.8e-09 toxp=1.5e-09 toxm=1.8e-09 vth0=0.3 k1=0.5 k2=-0.1 vsat=150000.0 u0=0.03 ua=1e-09 ub=1e-18 uc=-4.6e-11 rdsw=200.0 nfactor=1.5 voff=-0.1 cdsc=0.0 cdscd=0.0";
const std::string p_type = " parameters type=-1.0 toxe=1.8e-09 toxp=1.5e-09 toxm=1.8e-09 vth0=-0.35 k1=0.5 k2=-0.1 vsat=120000.0 u0=0.01 rdsw=400.0";
Card sized(bool n, double um) {
    char g[200];
    const double w = um * 1e-6;
    std::snprintf(g, sizeof g, "bsim4va 1 geometry w=%.6g l=1e-07 ad=%.6g as=%.6g pd=%.6g ps=%.6g", w, w * .25e-6, w * .25e-6, 2 * w + .5e-6, 2 * w + .5e-6);
    return make_card(g + (n ? n_type : p_type));
}

long evaluated = 0;
int kept = 53;                                          // bits of a device's voltages, currents and slopes (last/single.py)
inline double narrowed(double v) {
    if (kept == 53 || v == 0) return v;
    int e;
    const double m = std::frexp(v, &e);
    return std::ldexp(std::nearbyint(std::ldexp(m, kept)), e - kept);
}
const int B = 8;                                        // samples side by side: one card, eight lanes

// One device for B samples: adds its currents (and charges) into the callers' rows.
struct Outputs { double v[B][40]; };
void device(const Card& card, const double x[B][4], const double* const p[B], int parameter, Outputs& o) {
    double at[B][4];
    for (int s = 0; s < B; s++) for (int k = 0; k < 4; k++) at[s][k] = narrowed(x[s][k] - (k == 1 ? p[s][parameter] : 0));
    evaluate_points(card, B, at, o.v);
    for (int s = 0; s < B; s++) for (int k = 0; k < 20; k++) o.v[s][k] = narrowed(o.v[s][k] * (1 + p[s][parameter + 1]));
    evaluated += B;
}

template <int N> bool solve(double (&a)[N][N], double (&b)[N]) {        // Gauss with pivots; a and b are lost
    for (int k = 0; k < N; k++) {
        int best = k;
        for (int r = k + 1; r < N; r++) if (std::fabs(a[r][k]) > std::fabs(a[best][k])) best = r;
        if (a[best][k] == 0) return false;
        if (best != k) { std::swap(a[best], a[k]); std::swap(b[best], b[k]); }
        for (int r = k + 1; r < N; r++) { const double f = a[r][k] / a[k][k]; for (int c = k; c < N; c++) a[r][c] -= f * a[k][c]; b[r] -= f * b[k]; }
    }
    for (int k = N - 1; k >= 0; k--) { for (int c = k + 1; c < N; c++) b[k] -= a[k][c] * b[c]; b[k] /= a[k][k]; }
    return true;
}

// A device as terminals: an index of an unknown, or -1 - rail.
struct Placed { const Card* card; int node[4]; int parameter; };

// Residual and Jacobian of a DC circuit for B samples.
template <int N> void form(const std::vector<Placed>& devices, const double* rails, const double x[B][N], const double* const p[B], double f[B][N], double j[B][N][N]) {
    std::memset(f, 0, sizeof(double) * B * N);
    std::memset(j, 0, sizeof(double) * B * N * N);
    Outputs o;
    for (const Placed& d : devices) {
        double at[B][4];
        for (int s = 0; s < B; s++) for (int k = 0; k < 4; k++) at[s][k] = d.node[k] >= 0 ? x[s][d.node[k]] : rails[-1 - d.node[k]];
        device(*d.card, at, p, d.parameter, o);
        for (int s = 0; s < B; s++) for (int r = 0; r < 4; r++) if (d.node[r] >= 0) {
            f[s][d.node[r]] += o.v[s][r];
            for (int k = 0; k < 4; k++) if (d.node[k] >= 0) j[s][d.node[r]][d.node[k]] += o.v[s][4 + 4 * r + k];
        }
    }
}

template <int N> void newton(const std::vector<Placed>& devices, const double* rails, double x[B][N], const double* const p[B], double limit = .2, int most = 60) {
    for (int pass = 0; pass < most; pass++) {
        double f[B][N], j[B][N][N], worst = 0;
        form<N>(devices, rails, x, p, f, j);
        for (int s = 0; s < B; s++) {
            solve<N>(j[s], f[s]);
            for (int k = 0; k < N; k++) { const double d = std::max(-limit, std::min(limit, f[s][k])); x[s][k] -= d; worst = std::max(worst, std::fabs(d)); }
        }
        if (worst < 1e-10) return;
    }
}

// One unknown whose residual rises with it: Newton that a bracket keeps from running away.
void scalar(const std::vector<Placed>& devices, const double* rails, double x[B][1], const double* const p[B]) {
    double low[B], high[B];
    for (int s = 0; s < B; s++) { low[s] = -.3; high[s] = rails[1] + .3; }
    for (int pass = 0; pass < 80; pass++) {
        double f[B][1], j[B][1][1], worst = 0;
        form<1>(devices, rails, x, p, f, j);
        for (int s = 0; s < B; s++) {
            (f[s][0] > 0 ? high : low)[s] = x[s][0];
            double next = x[s][0] - f[s][0] / j[s][0][0];
            if (!(next > low[s] && next < high[s])) next = .5 * (low[s] + high[s]);
            worst = std::max(worst, std::fabs(next - x[s][0]));
            x[s][0] = next;
        }
        if (worst < 1e-10) return;
    }
}

const double* zeros() { static const std::vector<double> z(4096, 0.); return z.data(); }
template <class F> void in_blocks(long n, const double* p, int width, F f) {
    for (long at = 0; at < n; at += B) {
        const double* row[B];
        for (int s = 0; s < B; s++) row[s] = at + s < n ? p + (at + s) * width : zeros();
        f(at, row, (int)std::min<long>(B, n - at));
    }
}

} // namespace

extern "C" {
long evaluations() { return evaluated; }
void keep_bits(int bits) { kept = bits; }

void ota(int units, long n, const double* p, int passes, double* out) {
    static const Card pair = sized(true, 1.6), tail = sized(true, .8), load = sized(false, .8);
    const double rails[] = {0, 1.1, .5, .7};           // ground, supply, bias, input
    const int gnd = -1, vdd = -2, bias = -3, in = -4, T = 0, M = 1, O = 2;
    std::vector<Placed> devices;
    for (int u = 0; u < units; u++) {
        const Placed five[] = {{&tail, {T, bias, gnd, gnd}, 0}, {&pair, {M, in, T, gnd}, 2}, {&pair, {O, O, T, gnd}, 4}, {&load, {M, M, vdd, vdd}, 6}, {&load, {O, M, vdd, vdd}, 8}};
        for (Placed d : five) { d.parameter += 10 * u; devices.push_back(d); }
    }
    static double nominal[4096][3];
    static double matrix[4096][3][3];
    static std::vector<double> moved[4096];             // d(nodes)/d(parameters) at the nominal point
    if (nominal[units][2] == 0) {
        double x[B][3];
        for (auto& row : x) { row[T] = .2; row[M] = .6; row[O] = .6; }
        const double* zero[B];
        std::fill(zero, zero + B, zeros());
        newton<3>(devices, rails, x, zero);
        std::memcpy(nominal[units], x[0], sizeof x[0]);
        double f[B][3], j[B][3][3];
        form<3>(devices, rails, x, zero, f, j);
        std::memcpy(matrix[units], j[0], sizeof j[0]);
        const int d = 10 * units;
        std::vector<double> up(d, 0.), down(d, 0.);
        moved[units].resize(3 * d);
        for (int e = 0; e < d; e++) {                   // one residual a parameter: no solve but on the held factor
            up[e] = 1e-6; down[e] = -1e-6;
            const double* row[B] = {up.data(), down.data()};
            std::fill(row + 2, row + B, zeros());
            form<3>(devices, rails, x, row, f, j);
            double a[3][3], r[3];
            std::memcpy(a, matrix[units], sizeof a);
            for (int k = 0; k < 3; k++) r[k] = -(f[0][k] - f[1][k]) / 2e-6;
            solve<3>(a, r);
            for (int k = 0; k < 3; k++) moved[units][3 * e + k] = r[k];
            up[e] = down[e] = 0;
        }
    }
    in_blocks(n, p, 10 * units, [&](long at, const double* const* row, int count) {
        double x[B][3];
        for (auto& r : x) std::memcpy(r, nominal[units], sizeof r);
        if (passes == 0) newton<3>(devices, rails, x, row);
        if (passes < 0) for (int s = 0; s < count; s++) for (int e = 0; e < 10 * units; e++) for (int k = 0; k < 3; k++) x[s][k] += moved[units][3 * e + k] * row[s][e];
        for (int pass = 0; pass < std::abs(passes); pass++) {
            double f[B][3], j[B][3][3];
            form<3>(devices, rails, x, row, f, j);
            for (int s = 0; s < B; s++) { double a[3][3]; std::memcpy(a, matrix[units], sizeof a); solve<3>(a, f[s]); for (int k = 0; k < 3; k++) x[s][k] -= f[s][k]; }
        }
        for (int s = 0; s < count; s++) out[at + s] = x[s][O] - nominal[units][O];
    });
}

// The dc derivative of the offset by one solve with the transpose: exact, from one evaluation.
void ota_gradient(int units, double* out) {
    const double h = 1e-5;                              // parameters are smooth: a central difference is the oracle's job, this is cheap enough
    std::vector<double> p(2 * 10 * units * 10 * units, 0.), y(2 * 10 * units);
    const int d = 10 * units;
    for (int k = 0; k < d; k++) { p[(2 * k) * d + k] = h; p[(2 * k + 1) * d + k] = -h; }
    ota(units, 2 * d, p.data(), 0, y.data());
    for (int k = 0; k < d; k++) out[k] = (y[2 * k] - y[2 * k + 1]) / (2 * h);
}

void sram(long n, const double* p, double* out) {
    static const Card up = sized(false, .4), down = sized(true, .6), pass = sized(true, .4);
    const double rails[] = {0, .8};
    const int gnd = -1, vdd = -2;
    // Devices: 0 up_q, 1 down_q, 2 pass_q, 3 up_qb, 4 down_qb, 5 pass_qb; the cell holds q = 1.
    in_blocks(n, p, 12, [&](long at, const double* const* row, int count) {
        // The trip voltage of an inverter whose output its own pass device holds to a high bit line: input = output.
        auto trip = [&](int u, int d, int a, double x[B][1]) {
            const std::vector<Placed> inverter = {{&up, {0, 0, vdd, vdd}, 2 * u}, {&down, {0, 0, gnd, gnd}, 2 * d}, {&pass, {vdd, vdd, 0, gnd}, 2 * a}};
            for (int s = 0; s < B; s++) x[s][0] = .35;
            scalar(inverter, rails, x, row);
        };
        double write[B][1], read[B][1], trip_qb[B][1], trip_q[B][1];
        trip(3, 4, 5, trip_qb);                         // the inverter that q drives
        trip(0, 1, 2, trip_q);                          // the one qb drives
        // Write: the bit line pulls q down against its p device, whose gate is still at ground.
        const std::vector<Placed> pulled = {{&up, {0, gnd, vdd, vdd}, 0}, {&pass, {0, vdd, gnd, gnd}, 4}};
        for (int s = 0; s < B; s++) write[s][0] = .1;
        scalar(pulled, rails, write, row);
        // Read: the bit line lifts qb against its n device, whose gate is high.
        const std::vector<Placed> lifted = {{&down, {0, vdd, gnd, gnd}, 8}, {&pass, {vdd, vdd, 0, gnd}, 10}};
        for (int s = 0; s < B; s++) read[s][0] = .1;
        scalar(lifted, rails, read, row);
        for (int s = 0; s < count; s++) { out[2 * (at + s)] = trip_qb[s][0] - write[s][0]; out[2 * (at + s) + 1] = trip_q[s][0] - read[s][0]; }
    });
}

void ring(long n, const double* p, double* out, double* d_out) {
    static const Card up = sized(false, .8), down = sized(true, .4);
    const int N = 5, P = 4 * N;
    const double h = 10e-12, supply = 1.1, load = .5e-15;
    in_blocks(n, p, P, [&](long at, const double* const* row, int count) {
        double x[B][N], before[B][N], q[B][N], i[B][N] = {}, crossing[B][3] = {};
        int seen[B] = {};
        std::vector<double> t(d_out ? B * N * P : 0), dq(t.size()), di(t.size()), next_dq(t.size());   // dx/dp, dQ/dp, dI/dp
        std::vector<double> d_cross(d_out ? B * 3 * P : 0);
        const double start[N] = {1.1, 0, 1.1, 0, .55};
        for (int s = 0; s < B; s++) std::memcpy(x[s], start, sizeof start);
        Outputs o[2 * N];
        auto gather = [&](double f[B][N], double g[B][N][N], double qs[B][N], double c[B][N][N]) {
            std::memset(f, 0, sizeof(double) * B * N); std::memset(qs, 0, sizeof(double) * B * N);
            std::memset(g, 0, sizeof(double) * B * N * N); std::memset(c, 0, sizeof(double) * B * N * N);
            for (int k = 0; k < N; k++) {
                const int in = (k + N - 1) % N;
                for (int type = 0; type < 2; type++) {
                    const double rail = type ? 0 : supply;
                    double v[B][4];
                    for (int s = 0; s < B; s++) { v[s][0] = x[s][k]; v[s][1] = x[s][in]; v[s][2] = v[s][3] = rail; }
                    Outputs& w = o[2 * k + type];
                    device(type ? down : up, v, row, 4 * k + 2 * type, w);
                    for (int s = 0; s < B; s++) for (int r = 0; r < 2; r++) {
                        const int to = r ? in : k;
                        f[s][to] += w.v[s][r]; qs[s][to] += w.v[s][20 + r];
                        for (int m = 0; m < 2; m++) { const int by = m ? in : k; g[s][to][by] += w.v[s][4 + 4 * r + m]; c[s][to][by] += w.v[s][24 + 4 * r + m]; }
                    }
                }
                for (int s = 0; s < B; s++) { qs[s][k] += load * x[s][k]; c[s][k][k] += load; }
            }
        };
        double f[B][N], g[B][N][N], qs[B][N], c[B][N][N];
        auto partial_f = [&](int s, int k, int kind, double* rows, double* charge) {     // dF/dp and dQ/dp of parameter 2 k + kind, at nodes
            std::fill(rows, rows + N, 0.); std::fill(charge, charge + N, 0.);
            const Outputs& w = o[k];
            const int out_node = k / 2, in = (out_node + N - 1) % N;
            for (int r = 0; r < 2; r++) {
                const int to = r ? in : out_node;
                rows[to] += kind ? w.v[s][r] / (1 + row[s][2 * k + 1]) : -w.v[s][4 + 4 * r + 1];
                charge[to] += kind ? 0 : -w.v[s][24 + 4 * r + 1];
            }
        };
        gather(f, g, qs, c);
        std::memcpy(q, qs, sizeof q);
        if (d_out) for (int s = 0; s < B; s++) for (int a = 0; a < P; a++) { double fr[N], ch[N]; partial_f(s, a / 2, a % 2, fr, ch); for (int m = 0; m < N; m++) dq[(s * N + m) * P + a] = ch[m]; }
        bool first = true;                              // one step of backward Euler, then the trapezoid
        for (int step = 1; step < 4000 && *std::min_element(seen, seen + B) < 3; step++) {
            const double a = (first ? 1 : 2) / h, b = first ? 0 : 1;
            std::memcpy(before, x, sizeof x);
            double lu[B][N][N];
            for (int pass = 0; pass < 12; pass++) {
                gather(f, g, qs, c);
                double worst = 0;
                for (int s = 0; s < B; s++) {
                    double r[N], j[N][N];
                    for (int m = 0; m < N; m++) { r[m] = f[s][m] + a * (qs[s][m] - q[s][m]) - b * i[s][m]; for (int l = 0; l < N; l++) j[m][l] = lu[s][m][l] = g[s][m][l] + a * c[s][m][l]; }
                    solve<N>(j, r);
                    for (int m = 0; m < N; m++) { x[s][m] -= std::max(-.3, std::min(.3, r[m])); worst = std::max(worst, std::fabs(r[m])); }
                }
                if (worst < 1e-9) break;
            }
            for (int s = 0; s < B; s++) {
                if (d_out) for (int e = 0; e < P; e++) {
                    // J dx = -(dF/dp + a (dQ/dp - dQ_before) - b dI_before)
                    double fr[N], ch[N], r[N], j[N][N], now[N];
                    partial_f(s, e / 2, e % 2, fr, ch);
                    std::memcpy(j, lu[s], sizeof j);
                    for (int m = 0; m < N; m++) r[m] = -(fr[m] + a * (ch[m] - dq[(s * N + m) * P + e]) - b * di[(s * N + m) * P + e]);
                    solve<N>(j, r);
                    for (int m = 0; m < N; m++) { now[m] = ch[m]; for (int l = 0; l < N; l++) now[m] += c[s][m][l] * r[l]; }
                    const double was = t[(s * N) * P + e];
                    if (seen[s] < 3 && before[s][0] < .55 && x[s][0] >= .55) {
                        const double y0 = before[s][0] - .55, y1 = x[s][0] - .55, d = y1 - y0;
                        d_cross[(s * 3 + seen[s]) * P + e] = h * (-was * d + y0 * (r[0] - was)) / (d * d);
                    }
                    for (int m = 0; m < N; m++) { double& dqm = dq[(s * N + m) * P + e]; double& dim = di[(s * N + m) * P + e]; dim = a * (now[m] - dqm) - b * dim; dqm = now[m]; t[(s * N + m) * P + e] = r[m]; }
                }
                for (int m = 0; m < N; m++) { double charge = qs[s][m]; i[s][m] = a * (charge - q[s][m]) - b * i[s][m]; q[s][m] = charge; }
                if (seen[s] < 3 && before[s][0] < .55 && x[s][0] >= .55) crossing[s][seen[s]++] = (step - 1 + (.55 - before[s][0]) / (x[s][0] - before[s][0])) * h;
            }
            first = false;
        }
        for (int s = 0; s < count; s++) {
            out[at + s] = (crossing[s][2] - crossing[s][1]) * 1e12;
            if (d_out) for (int e = 0; e < P; e++) d_out[(at + s) * P + e] = (d_cross[(s * 3 + 2) * P + e] - d_cross[(s * 3 + 1) * P + e]) * 1e12;
        }
    });
}
}
