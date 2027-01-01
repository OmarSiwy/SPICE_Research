//! What a window's kernels read and write, by address, as the host lays it
//! out (`tables.zig`) and both the host and a card see it. A row's (an
//! entry's, a site's) steps lie side by side, `[row * lanes + lane]`; what
//! outlives a round lies in pools of `slots` planes, `[row * slots + slot]`,
//! where a step keeps its slot as it moves to the front and into the past,
//! so nothing is copied. Residuals, charges and the basis are f64; the
//! matrices, the held inverses and the directions f32. Steps past the
//! window's end hold zeros.
//! Cites: `research/campaign/card/core/README.md`.
//!
//! Contents:
//! - `pub const lanes_max`, `basis_max`, `parts`, `slots_max`, `piece_lanes`, `group_pieces`, `group_rows`: the sizes the kernels are written for.
//! - `pub const leap`, `sharper`: what nothing foretold.
//! - `pub const none`: no row, no entry.
//! - `pub fn groupsOf(rows: usize, threads: usize) u32`: the groups of a launch.
//! - `pub const Round`, `Piece`, `Product`, `Term`, `View`, `Call`: `extern struct`s, what a launch reads.

const std = @import("std");
const exec = @import("exec");
const Global = exec.device.Global;

/// No row, no entry.
pub const none = std.math.maxInt(u32);
/// Threads of a chain through time, so the widest window.
pub const lanes_max = 16;
/// Directions of a solve.
pub const basis_max = 40;
/// Sums a dot product is made in, whatever the rows.
pub const parts = 64;
/// The most planes of a pool: a window and its past.
pub const slots_max = lanes_max + 3;
/// The steps one stage of the held solve takes: every other one.
pub const piece_lanes = lanes_max / 2;
/// How far an unknown goes in a step that leaps (`sweep.leaps`, `kernels.Leaps`), in volts: under what a latch of any supply goes, or a junction that turns on.
pub const leap = 0.5;
/// And how many times as far as in the step before it: what swings on, however high, is foretold.
pub const sharper = 4.0;
/// Pieces of rows a group takes in a held product.
pub const group_pieces = exec.group.size / piece_lanes;
/// Rows a group of `lanes_max` threads a row takes.
pub const group_rows = exec.group.size / lanes_max;

/// One round, a column a step of the window. The host writes it, the card its last fields.
pub const Round = extern struct {
    /// Steps in the window now, and those just published, by slot.
    live: u32,
    published: [lanes_max]u32,
    /// The slots of a step and of the three before it; the slot the limiter starts from, or `abi.no_seed`; the held inverse.
    slot: [lanes_max]u32,
    before: [3][lanes_max]u32,
    seed: [lanes_max]u32,
    held: [lanes_max]u32,
    /// The weights of a charge, of the charge and of the current before it.
    current: [lanes_max]f64,
    previous: [lanes_max]f64,
    slope: [lanes_max]f64,
    /// One over the last three steps, over the sums of two and two of them, over all.
    per: [6][lanes_max]f64,
    /// The solution in the basis.
    solution: [basis_max]f64,
    /// Whether a step's iterate moves (1), goes on behind the first (2) or is the first's own (0), and the weight of each slot in it; the last published slot; the
    /// band a guess is held to, but for the first step's, which starts as ngspice starts it.
    moves: [lanes_max]u32,
    weights: [lanes_max][slots_max]f64,
    settled: u32,
    band: [2]f64,
    /// The most a node moves in one iteration, infinite where every device limits itself (`Window.stride`).
    stride: f64,
    /// The card's: Newton's worst ratio to its tolerance, raised; the step bounds at order 1 and 2, the second squared, lowered; whether a transistor was limited; whether
    /// a node stands over `View.loose_over`.
    worst: [lanes_max]f64,
    bound: [2][lanes_max]f64,
    limited: [lanes_max]u32,
    loose: [lanes_max]u32,
    /// The card's: whether a step leaps (`kernels.Leaps`).
    leaps: [lanes_max]u32,
    /// The largest residual of a step or of one before it, in tolerances, at least 1: what the solve weighs the step's rows by.
    size: [lanes_max]f32,
};

/// Entries `from .. to` of a row of a held product, and the upper half of all their columns; the first piece of a row knows how many it has, the others 0.
pub const Piece = extern struct { from: u32, to: u32, row: u32, count: u16, upper: u16 };

/// One of the two products of every held inverse, one inverse after another: groups of pieces.
/// `others` is the lower half of an entry's column.
pub const Product = extern struct { groups: Global(u32), pieces: Global(Piece), others: Global(u16), values: Global(f32) };

/// A cell of a site's charge; or a partial of it, by row `row` of `x` against row `against`. The top bit of `at` is a sign.
pub const Term = extern struct { at: u32, row: u32 = 0, against: u32 = 0 };

/// Every plane and table.
pub const View = extern struct {
    round: Global(Round),
    /// In slots: the iterates, a row an unknown, then the sources' nodes, then ground; the matrix's rows' charges
    /// and currents; those of the sites that bound a step.
    x: Global(f64),
    charge: Global(f64),
    rate: Global(f64),
    site_charge: Global(f64),
    site_rate: Global(f64),
    /// The transistors' currents and charges, their partials; the rows' static currents; the matrices `G`, `C` and `G + w C`.
    cells: Global(f64),
    partials: Global(f32),
    static: Global(f64),
    g: Global(f32),
    c: Global(f32),
    a: Global(f32),
    /// The matrix by rows, a source's row cut into parts behind the unknowns'; each entry's column, a row of `x`;
    /// what linear elements put there; each unknown's diagonal.
    entry_starts: Global(u32),
    entry_columns: Global(u32),
    entry_g: Global(f64),
    entry_c: Global(f64),
    diagonal: Global(u32),
    /// The cells a row's current and charge sum, the partials an entry of `g` and of `c` sums; the top bit is a sign.
    starts: [4]Global(u32),
    terms: [4]Global(u32),
    /// A transistor's site: its charge's cell and its partials, the rows they are taken by and against, one over how many devices the charge is of.
    /// Behind those the sites of any other form: where in `site_terms` their cells begin, their partials, and both end. A capacitor's: its two rows and its farads.
    site_cells: Global([4]u32),
    site_rows: Global([4]u32),
    site_scale: Global(f64),
    site_terms: Global(Term),
    /// The rows of `x` that devices evaluated by the host read, and all their planes side by side.
    shown_of: Global(u32),
    shown: Global(f64),
    /// What each part of a source's row takes in after the update; the sources' values; the published unknowns, step by step.
    fed: Global(f64),
    source_x: Global(f64),
    out: Global(f64),
    /// The solve: the basis, the directions, the vector in the making, its scale, each row's inverted diagonal, the
    /// stages' vectors, the update. A direction, a guess and the update have a row for each of `x`.
    v: Global(f64),
    z: Global(f32),
    w: Global(f64),
    scale: Global(f32),
    pivot: Global(f32),
    right: Global(f32),
    middle: Global(f32),
    guess: Global(f32),
    dx: Global(f32),
    sums: Global(f64),
    /// The held inverses: down by rows, up by columns; one over the factor's pivots, an inverse after another, 1 for a part of a long row.
    products: [2]Product,
    held_pivot: Global(f32),
    unknowns: u32,
    /// Rows of a held product: the unknowns, then room for the parts of its long rows.
    held_rows: u32,
    /// Rows of the matrix, and of `x`.
    matrix_rows: u32,
    rows: u32,
    entries: u32,
    /// Where the sites of one charge and three partials end, and those of any other form; the capacitors' follow.
    transistor_sites: u32,
    listed_sites: u32,
    sites: u32,
    shown_rows: u32,
    lanes: u32,
    slots: u32,
    reltol: f64,
    vntol: f64,
    /// The volts beside which a step is asked for its balance (`nonlinear.balance.looseOver`).
    loose_over: f64,
    abstol: f64,
    chgtol: f64,
    trtol: f64,
};

/// What every kernel takes: the view, and numbers of its own: a direction or a count, a stage, a held inverse and its first group.
pub const Call = extern struct { view: View, index: u32 = 0, stage: u32 = 0, held: u32 = 0, first: u32 = 0 };

/// Groups for `rows` rows of `threads` threads each.
pub fn groupsOf(rows: usize, threads: usize) u32 {
    return @intCast(@divCeil(rows * threads, exec.group.size));
}
