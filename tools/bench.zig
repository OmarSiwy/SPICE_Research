//! The bench entry: the registered cases in, one TSV row per case out. Today
//! it lists the cases and runs none; the bench builder owns the body that
//! runs a case, fills the ledger and names the weakest region.
//! Cites: build brief 4.11 ("One command"); docs/ARCHITECTURE.md section 11.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`: `zig build bench`, with `-Dcase=<name>` to pick one.

const std = @import("std");
const cases = @import("cases");
const options = @import("bench_options");

pub fn main(init: std.process.Init) !void {
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;

    try out.writeAll("case\trow\tsize\tanalysis\tbinding\n");
    var listed: u32 = 0;
    for (cases.entries) |entry| {
        if (options.case) |wanted| if (!std.mem.eql(u8, wanted, entry.name)) continue;
        try out.print("{s}\t{s}\t{d}\t{t}\t{t}\n", .{ entry.name, entry.row, entry.size, entry.analysis, entry.binding });
        listed += 1;
    }
    try out.flush();

    if (options.case) |wanted| if (listed == 0) {
        std.debug.print("bench: no case named '{s}'; {d} cases are registered\n", .{ wanted, cases.entries.len });
        return error.UnknownCase;
    };
}
