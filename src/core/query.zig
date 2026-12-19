//! The tag a result, a schema and a `.meas` card carry: which analysis made
//! them. The output layer switches on it, and an analysis names its own tag
//! when it fills a `QuerySchema` (`result.zig`).
//! Cut from ESpice `src/core/query.zig` (docs/PROVENANCE.md): `Kind` and its
//! test are verbatim. The `Query` union the first doc comment names, the
//! per-analysis option structs and `QueryId` describe ESpice's engine, the
//! output layer reads none of them, and they stayed behind.
//! Cites: ESpice include/espice.h (the `Kind` tag values are its C ABI).
//!
//! Contents:
//! - `pub const Kind = enum(u8)`, `Kind.transient(kind: Kind) bool`

const std = @import("std");

/// Tag of `Query`: one per analysis.
pub const Kind = enum(u8) {
    ac,
    dc,
    dcmatch,
    disto,
    envelope,
    four,
    hb,
    matex,
    mc,
    noise,
    op,
    pac,
    pnoise,
    pss,
    pxf,
    pz,
    qpss,
    sens,
    sp,
    stb,
    temp,
    tf,
    tran,
    tran_noise,
    // Appended after the alphabetical block: the tag values are the C ABI
    // (include/espice.h).
    hbac,
    hbnoise,
    hbxf,
    phasenoise,
    lstb,
    acxf,
    dcxf,
    dcinc,
    fft,
    acmatch,
    dcsens,
    hblin,

    /// Runs off a transient operating point (ngspice MODETRANOP) and starts
    /// its devices in `.ic` rather than `.dc` state.
    pub fn transient(kind: Kind) bool {
        return switch (kind) {
            .tran, .four, .fft, .tran_noise, .envelope, .matex, .pss, .qpss, .pnoise, .pac, .pxf => true,
            .ac, .dc, .dcmatch, .disto, .hb, .mc, .noise, .op, .pz, .sens, .sp, .stb, .temp, .tf, .hbac, .hbnoise, .hbxf, .phasenoise, .lstb, .acxf, .dcxf, .dcinc, .acmatch, .dcsens, .hblin => false,
        };
    }
};

// ---- tests ----

test "every transient-family query runs off the transient operating point" {
    // MATEX integrates in time like .tran, so it starts from MODETRANOP (#27).
    inline for (.{ Kind.tran, Kind.matex, Kind.envelope, Kind.pss }) |k| try std.testing.expect(k.transient());
    try std.testing.expect(!Kind.dc.transient());
}
