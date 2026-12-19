//! The conformance check of a globbed file: a file's namespace and a table
//! of required declarations in, nothing out when it conforms and a compile
//! error naming the file and the declaration when it does not. No check here
//! can raise a compiler error of its own, so the message is always this
//! file's.
//! Cites: build brief 4.5 ("A comptime check fails the build, naming the
//! file and the missing declaration"); the round-3 registry
//! `toolchain/registry/src/contract.zig` (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Shape = union(enum)`: what kind of declaration is required.
//! - `pub const Generic = struct`: the parameter and return types of a generic function.
//! - `pub const Required = struct`: one required declaration.
//! - `pub fn conform(comptime M: type, comptime path: []const u8, comptime required: []const Required, comptime Linked: type) void`
//! - `pub fn linkedTag(comptime Linked: type, comptime literal: anytype) Linked`: the tag an enum literal names.

const std = @import("std");

/// What kind of declaration a contract requires.
pub const Shape = union(enum) {
    /// A string: `[]const u8` or a string literal.
    text,
    /// A `bool`.
    flag,
    /// A non-negative integer that fits `u32`.
    count,
    /// A value of exactly this type.
    exactly: type,
    /// A value of this enum type, or an enum literal naming one of its tags.
    tag_of: type,
    /// An enum literal naming a tag of the linked registry (a file that exists).
    link,
    /// A type.
    type_declaration,
    /// A function, of any signature.
    function,
    /// A function of the type this computes from the file's namespace: a
    /// signature that names the file's own `Params`.
    signature: fn (comptime type) type,
    /// A generic function with the parameter and return types this computes
    /// from the file's namespace and the linked registry's tags.
    generic: fn (comptime type, comptime type) Generic,
    /// An enum literal, resolved by the code that reads it.
    literal,
    /// Anything, as long as it is declared.
    declared,
};

/// The types of a generic function: one per parameter, `null` where the
/// type depends on an earlier comptime parameter, and the return type.
pub const Generic = struct { params: []const ?type, result: type };

/// One required declaration: its name, the signature shown in the error
/// message, and the shape checked.
pub const Required = struct {
    name: []const u8,
    signature: []const u8,
    shape: Shape,
};

/// Fails the build unless `M`, the namespace of the file at `path`, declares
/// everything in `required`. The error is
/// "`path`: missing declaration `signature`" or
/// "`path`: declaration `name` has type `T`, expected `signature`".
/// `Linked` is the tag enum of the registry that `.link` shapes resolve
/// against, or `void` when the contract has none.
pub fn conform(comptime M: type, comptime path: []const u8, comptime required: []const Required, comptime Linked: type) void {
    comptime {
        for (required) |r| {
            if (!@hasDecl(M, r.name)) @compileError(path ++ ": missing declaration `" ++ r.signature ++ "`");
            const Declared = @TypeOf(@field(M, r.name));
            if (!matches(M, r, Declared, Linked)) @compileError(path ++ ": declaration `" ++ r.name ++
                "` has type `" ++ @typeName(Declared) ++ "`, expected `" ++ r.signature ++ "`");
            if (r.shape == .link and !@hasField(Linked, @tagName(@field(M, r.name)))) @compileError(path ++
                ": declaration `" ++ r.name ++ "` names `" ++ @tagName(@field(M, r.name)) ++
                "`, which is no file of the linked registry");
        }
    }
}

/// The tag of `Linked` that the enum literal `literal` names. Call it only
/// after `conform` has accepted the declaration.
pub fn linkedTag(comptime Linked: type, comptime literal: anytype) Linked {
    return @field(Linked, @tagName(literal));
}

// ---- private ----

/// Whether a declaration of type `Declared` has the shape `r.shape`.
fn matches(comptime M: type, comptime r: Required, comptime Declared: type, comptime Linked: type) bool {
    const info = @typeInfo(Declared);
    return switch (r.shape) {
        .text => isText(Declared),
        .flag => Declared == bool,
        .count => switch (info) {
            .comptime_int => @field(M, r.name) >= 0 and @field(M, r.name) <= std.math.maxInt(u32),
            .int => |int| int.signedness == .unsigned and int.bits <= 32,
            else => false,
        },
        .exactly => |T| Declared == T,
        .tag_of => |E| Declared == E or (info == .enum_literal and @hasField(E, @tagName(@field(M, r.name)))),
        .link => Linked != void and info == .enum_literal,
        .type_declaration => Declared == type,
        .function => info == .@"fn",
        .signature => |of| Declared == of(M),
        .generic => |of| info == .@"fn" and sameGeneric(info.@"fn", of(M, Linked)),
        .literal => info == .enum_literal,
        .declared => true,
    };
}

/// Whether a function with type info `function` has exactly the types `expected`.
fn sameGeneric(comptime function: std.lang.Type.Fn, comptime expected: Generic) bool {
    if (function.return_type != expected.result) return false;
    if (function.param_types.len != expected.params.len) return false;
    for (function.param_types, expected.params) |actual, wanted| if (actual != wanted) return false;
    return true;
}

/// Whether `T` is `[]const u8` or the type of a string literal.
fn isText(comptime T: type) bool {
    if (T == []const u8) return true;
    const info = @typeInfo(T);
    if (info != .pointer) return false;
    if (info.pointer.size != .one) return false;
    const child = @typeInfo(info.pointer.child);
    return child == .array and child.array.child == u8;
}

// ---- tests ----

const Conforming = struct {
    pub const name = "conforming";
    pub const forms_lane_batches = true;
    pub const size = 10_000;
    pub const requires: std.EnumSet(Color) = .initOne(.red);
    pub const binding = .green;
    pub const default_technique = .blue;
    pub const Params = struct { step: f64 };
    pub fn run() void {}
};

const Color = enum { red, green, blue };

test conform {
    // Oracle: a hand-written namespace that meets every shape compiles. The failing side
    // is tests/registry/*_missing and *_wrong, which must fail with this file's messages.
    comptime conform(Conforming, "tests/conforming.zig", &.{
        .{ .name = "name", .signature = "pub const name: []const u8", .shape = .text },
        .{ .name = "forms_lane_batches", .signature = "pub const forms_lane_batches: bool", .shape = .flag },
        .{ .name = "size", .signature = "pub const size: u32", .shape = .count },
        .{ .name = "requires", .signature = "pub const requires: Set", .shape = .{ .exactly = std.EnumSet(Color) } },
        .{ .name = "binding", .signature = "pub const binding: Color", .shape = .{ .tag_of = Color } },
        .{ .name = "default_technique", .signature = "pub const default_technique", .shape = .link },
        .{ .name = "Params", .signature = "pub const Params: type", .shape = .type_declaration },
        .{ .name = "run", .signature = "pub fn run", .shape = .function },
        .{ .name = "name", .signature = "pub const name", .shape = .declared },
    }, Color);
    try std.testing.expectEqual(Color.blue, comptime linkedTag(Color, Conforming.default_technique));
}
