//! Approximate minimum degree: the pattern of a matrix with a zero-free
//! diagonal in, a fill-reducing elimination order out (`order[k]` is the
//! column eliminated at step `k`), computed on the symmetrized pattern
//! A + A^T. Quotient graph with approximate external degrees, aggressive
//! absorption, hashed supervariable detection and mass elimination; rows
//! dense enough to join every front (degree at least max(16, 10 sqrt(n)),
//! a circuit's supply rails) leave the graph and are ordered last.
//! Cites: Amestoy, Davis and Duff, "An approximate minimum degree ordering
//! algorithm", SIAM J. Matrix Anal. Appl. 17(4), 1996; ported from ESpice
//! `main` `src/solver/amd.zig` at 9578555 (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!u64`: the order, and what its factor costs.

const std = @import("std");
const take = @import("core").take;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// No variable, element or bucket entry.
const none: u32 = std.math.maxInt(u32);

/// Tags a span's first word in place of its value while `compact` sweeps.
const span_tag: u32 = 1 << 31;

/// Times a quotient graph that outgrew its slab starts over in one twice
/// the size. The graph never holds more than the symmetrized pattern it
/// starts from (each new element's list fits in the lists it absorbs), but
/// the per-variable element lists grow with slack and can outrun the slab
/// on a pathological pattern; 2^4 times the first slab has never been needed.
const doublings_max = 4;

/// Doubly-linked lists of variables by approximate degree: O(1) insert and remove.
const Buckets = struct {
    /// The first variable of each degree, or `none`.
    head: []u32,
    next: []u32,
    previous: []u32,

    fn insert(buckets: Buckets, degree: u32, variable: u32) void {
        assert(buckets.head[degree] != variable);
        buckets.next[variable] = buckets.head[degree];
        buckets.previous[variable] = none;
        if (buckets.head[degree] != none) buckets.previous[buckets.head[degree]] = variable;
        buckets.head[degree] = variable;
    }

    fn remove(buckets: Buckets, degree: u32, variable: u32) void {
        if (buckets.previous[variable] == none) assert(buckets.head[degree] == variable);
        if (buckets.previous[variable] != none) {
            buckets.next[buckets.previous[variable]] = buckets.next[variable];
        } else {
            buckets.head[degree] = buckets.next[variable];
        }
        if (buckets.next[variable] != none) buckets.previous[buckets.next[variable]] = buckets.previous[variable];
    }
};

/// The two lists of every variable, for a comparison of two variables.
const Lists = struct {
    adjacency: []const u32,
    adjacency_start: []const u32,
    adjacency_len: []const u32,
    elements: []const u32,
    element_start: []const u32,
    element_len: []const u32,
};

/// Writes `elimination[k]`, the column eliminated at step `k` of
/// approximate minimum degree on the pattern's A + A^T (the diagonal is
/// ignored). Returns the multiply-add pairs of the symmetric factor under
/// that order, read off the fronts as they form: exact but for the rows
/// left out as dense, so a lower bound where there are any. One scratch slab from `gpa`, freed before it returns. About
/// O(nnz) time per step's front, O(5 nnz + 30 n) words of scratch.
/// Asserts that `column_starts` has one entry per column and one more, that
/// every row is below the column count, and that the count is below 2^31.
pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!u64 {
    const n = elimination.len;
    assert(column_starts.len == n + 1);
    assert(rows.len == column_starts[n]);
    assert(n < span_tag);
    if (n == 0) return 0;
    var room: usize = 1;
    for (0..doublings_max + 1) |_| {
        if (try orderInSlab(gpa, column_starts, rows, elimination, room)) |pairs| {
            assertPermutation(elimination);
            return pairs;
        }
        room *= 2;
    }
    unreachable;
}

// ---- private ----

/// One run of the ordering in a slab `room` times the first size, and the
/// pairs of its factor. Returns null, with `elimination` partly written, when the quotient graph
/// outgrew it.
fn orderInSlab(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32, room: usize) Allocator.Error!?u64 {
    const n: u32 = @intCast(elimination.len);
    const n_words: usize = n;
    const adjacency_words = room * (4 * rows.len + 4 * n_words + 16);
    const element_words = room * (8 * n_words + rows.len);
    const slab = try gpa.alloc(u32, adjacency_words + element_words + 23 * n_words + 1);
    defer gpa.free(slab);
    var rest = slab;

    // Each live variable's neighbours, packed spans; an eliminated variable
    // becomes an element and its span then lists the element's members.
    const adjacency = take(&rest, adjacency_words);
    const adjacency_start = take(&rest, n);
    const adjacency_len = take(&rest, n);
    // Each variable's adjacent elements, bump-allocated with 2x growth.
    const elements = take(&rest, element_words);
    const element_start = take(&rest, n);
    const element_len = take(&rest, n);
    const element_room = take(&rest, n);
    // Supervariable size; 0 once absorbed, eliminated or deferred as dense.
    const weight = take(&rest, n);
    // 1 while an element is live.
    const live = take(&rest, n);
    // An element's weight: the sum of its members' weights.
    const element_size = take(&rest, n);
    // Approximate external degree.
    const degree = take(&rest, n);
    // Per element touched this step: its weight outside the new element.
    const outside = take(&rest, n);
    // Epoch marks, so nothing is cleared between steps.
    const mark = take(&rest, n);
    const outside_mark = take(&rest, n);
    const hash_key = take(&rest, n);
    const bucket_head = take(&rest, n);
    const bucket_next = take(&rest, n);
    const buckets_used = take(&rest, n);
    // Supervariable merge chains.
    const merged_next = take(&rest, n);
    // The new element's members; the dense rows at the tail.
    const members = take(&rest, n);
    const touched = take(&rest, n);
    const first_word = take(&rest, n);
    const by_degree: Buckets = .{ .head = take(&rest, n_words + 1), .next = take(&rest, n), .previous = take(&rest, n) };
    assert(rest.len == 0);
    @memset(element_len, 0);
    @memset(weight, 1);
    @memset(live, 0);
    @memset(mark, 0);
    @memset(outside_mark, 0);
    @memset(bucket_head, none);
    @memset(merged_next, none);
    @memset(by_degree.head, none);
    var epoch: u32 = 0;
    var outside_epoch: u32 = 0;

    // The symmetrized adjacency: count, place the spans, scatter, deduplicate.
    @memset(degree, 0);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
        if (row == column) continue;
        degree[column] += 1;
        degree[row] += 1;
    };
    var adjacency_top: usize = 0;
    for (0..n) |variable| {
        adjacency_start[variable] = @intCast(adjacency_top);
        adjacency_top += degree[variable];
    }
    @memset(degree, 0);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
        if (row == column) continue;
        adjacency[adjacency_start[column] + degree[column]] = row;
        degree[column] += 1;
        adjacency[adjacency_start[row] + degree[row]] = @intCast(column);
        degree[row] += 1;
    };
    for (0..n) |variable| {
        epoch += 1;
        var kept: u32 = 0;
        const start = adjacency_start[variable];
        for (0..degree[variable]) |at| {
            const neighbour = adjacency[start + at];
            if (mark[neighbour] == epoch) continue;
            mark[neighbour] = epoch;
            adjacency[start + kept] = neighbour;
            kept += 1;
        }
        adjacency_len[variable] = kept;
    }

    // Dense rows leave the quotient graph and are eliminated last.
    const root: u32 = std.math.sqrt(n);
    const dense_degree: u32 = @max(16, 10 * root);
    var dense_count: u32 = 0;
    for (adjacency_len[0..n]) |len| dense_count += @intFromBool(len >= dense_degree);
    const sparse_count = n - dense_count;
    var dense_at: u32 = 0;
    for (0..n) |variable| {
        if (adjacency_len[variable] < dense_degree) continue;
        weight[variable] = 0;
        members[sparse_count + dense_at] = @intCast(variable);
        dense_at += 1;
    }
    if (dense_count > 0) for (0..n) |variable| {
        if (weight[variable] == 0) continue;
        var kept: u32 = 0;
        const start = adjacency_start[variable];
        for (0..adjacency_len[variable]) |at| {
            const neighbour = adjacency[start + at];
            if (weight[neighbour] == 0) continue;
            adjacency[start + kept] = neighbour;
            kept += 1;
        }
        adjacency_len[variable] = kept;
    };

    var element_top: usize = 0;
    for (0..n) |variable| {
        element_start[variable] = @intCast(element_top);
        element_room[variable] = 4;
        element_top += 4;
    }
    for (0..n) |variable| {
        if (weight[variable] == 0) continue;
        degree[variable] = adjacency_len[variable];
        by_degree.insert(degree[variable], @intCast(variable));
    }

    const bucket_mask = std.math.floorPowerOfTwo(u32, n) - 1;
    var smallest_degree: u32 = 0;
    var step: u32 = 0;
    var pairs: u64 = 0;
    // Each pass eliminates one variable and every variable merged into it.
    while (step < sparse_count) {
        // A live variable remains, so some bucket at or above the smallest degree holds it.
        while (by_degree.head[smallest_degree] == none) {
            smallest_degree += 1;
            assert(smallest_degree <= n);
        }
        const pivot = by_degree.head[smallest_degree];
        by_degree.remove(degree[pivot], pivot);

        // The new element's members: the pivot's variables and every member of
        // its elements, which the new element absorbs.
        epoch += 1;
        mark[pivot] = epoch;
        var member_count: u32 = 0;
        for (adjacency[adjacency_start[pivot]..][0..adjacency_len[pivot]]) |variable| {
            members[member_count] = variable;
            member_count += isNew(weight, mark, epoch, variable);
            mark[variable] = epoch;
        }
        for (elements[element_start[pivot]..][0..element_len[pivot]]) |element| {
            if (live[element] == 0) continue;
            for (adjacency[adjacency_start[element]..][0..adjacency_len[element]]) |variable| {
                members[member_count] = variable;
                member_count += isNew(weight, mark, epoch, variable);
                mark[variable] = epoch;
            }
            live[element] = 0;
        }

        const pivot_weight = weight[pivot];
        weight[pivot] = 0;
        live[pivot] = 1;
        if (adjacency_top + member_count > adjacency.len) {
            // The pivot's variable list is spent: its members are in `members`.
            adjacency_len[pivot] = 0;
            adjacency_top = compact(adjacency, adjacency_top, adjacency_start, adjacency_len, weight, live, first_word);
            if (adjacency_top + member_count > adjacency.len) return null;
        }
        adjacency_start[pivot] = @intCast(adjacency_top);
        adjacency_len[pivot] = member_count;
        @memcpy(adjacency[adjacency_top..][0..member_count], members[0..member_count]);
        adjacency_top += member_count;
        var pivot_size: u32 = 0;
        for (members[0..member_count]) |variable| {
            pivot_size += weight[variable];
            by_degree.remove(degree[variable], variable);
        }
        element_size[pivot] = pivot_size;
        // The front's columns, each with the members and the pivot's later columns below it.
        for (0..pivot_weight) |later| pairs += (@as(u64, pivot_size) + later) * (pivot_size + later);

        // Each element touching a member: its weight outside the new element,
        // in one scan of the members' element lists.
        outside_epoch += 1;
        var touched_count: u32 = 0;
        for (members[0..member_count]) |variable| {
            for (elements[element_start[variable]..][0..element_len[variable]]) |element| {
                // What this writes of an element no longer live nobody reads.
                touched[touched_count] = element;
                touched_count += isNew(live, outside_mark, outside_epoch, element);
                const left = if (outside_mark[element] == outside_epoch) outside[element] else element_size[element];
                outside[element] = left -| weight[variable];
                outside_mark[element] = outside_epoch;
            }
        }
        // Aggressive absorption: an element inside the new one is redundant.
        for (touched[0..touched_count]) |element| {
            if (outside[element] == 0) live[element] = 0;
        }

        // Per member: prune its lists, add the new element, bound its degree, and sum what is left as its key.
        for (members[0..member_count]) |variable| {
            var element_sum: u32 = 0;
            var kept: u32 = 0;
            var key: u32 = pivot;
            for (elements[element_start[variable]..][0..element_len[variable]]) |element| {
                elements[element_start[variable] + kept] = element;
                const stays = live[element];
                kept += stays;
                element_sum += stays * outside[element];
                key +%= stays *% element;
            }
            if (kept < element_room[variable]) {
                elements[element_start[variable] + kept] = pivot;
            } else {
                const grown: u32 = (kept + 1) * 2;
                if (element_top + grown > elements.len) {
                    element_len[variable] = kept;
                    element_top = compact(elements, element_top, element_start, element_len, weight, weight, first_word);
                    // Compacted spans have no slack left.
                    @memcpy(element_room, element_len);
                    if (element_top + grown > elements.len) return null;
                }
                @memcpy(elements[element_top..][0..kept], elements[element_start[variable]..][0..kept]);
                elements[element_top + kept] = pivot;
                element_start[variable] = @intCast(element_top);
                element_room[variable] = grown;
                element_top += grown;
            }
            element_len[variable] = kept + 1;

            var variable_sum: u32 = 0;
            var variables_kept: u32 = 0;
            const start = adjacency_start[variable];
            for (adjacency[start..][0..adjacency_len[variable]]) |neighbour| {
                adjacency[start + variables_kept] = neighbour;
                const stays = isNew(weight, mark, epoch, neighbour);
                variables_kept += stays;
                variable_sum += stays * weight[neighbour];
                key +%= stays *% neighbour;
            }
            adjacency_len[variable] = variables_kept;
            hash_key[variable] = key;
            const ceiling: u32 = sparse_count - step - pivot_weight;
            degree[variable] = @min(variable_sum + (pivot_size - weight[variable]) + element_sum, ceiling);
        }

        // Supervariables: members of one key lie in one bucket, and those alone are compared.
        var used_count: u32 = 0;
        for (members[0..member_count]) |variable| {
            const bucket = hash_key[variable] & bucket_mask;
            if (bucket_head[bucket] == none) {
                buckets_used[used_count] = bucket;
                used_count += 1;
            }
            bucket_next[variable] = bucket_head[bucket];
            bucket_head[bucket] = variable;
        }
        for (buckets_used[0..used_count]) |bucket| {
            var first = bucket_head[bucket];
            while (first != none) : (first = bucket_next[first]) {
                if (weight[first] == 0) continue;
                var second = bucket_next[first];
                while (second != none) : (second = bucket_next[second]) {
                    if (weight[second] == 0 or hash_key[second] != hash_key[first]) continue;
                    const lists: Lists = .{ .adjacency = adjacency, .adjacency_start = adjacency_start, .adjacency_len = adjacency_len, .elements = elements, .element_start = element_start, .element_len = element_len };
                    if (!sameLists(lists, mark, &epoch, first, second)) continue;
                    degree[first] -= @min(degree[first], weight[second]);
                    weight[first] += weight[second];
                    weight[second] = 0;
                    // A merge chain is acyclic: each variable joins one once.
                    var tail = second;
                    while (merged_next[tail] != none) tail = merged_next[tail];
                    merged_next[tail] = merged_next[first];
                    merged_next[first] = second;
                }
            }
            bucket_head[bucket] = none;
        }

        for (members[0..member_count]) |variable| {
            if (weight[variable] == 0) continue;
            by_degree.insert(degree[variable], variable);
            smallest_degree = @min(smallest_degree, degree[variable]);
        }

        // Mass elimination: the pivot and every variable merged into it.
        elimination[step] = pivot;
        step += 1;
        var merged = merged_next[pivot];
        while (merged != none) : (merged = merged_next[merged]) {
            elimination[step] = merged;
            step += 1;
        }
    }
    assert(step == sparse_count);
    @memcpy(elimination[step..][0..dense_count], members[sparse_count..][0..dense_count]);
    return pairs;
}

/// 1 where `variable` is live and not marked yet.
inline fn isNew(live: []const u32, mark: []const u32, epoch: u32, variable: u32) u32 {
    return @intFromBool(live[variable] != 0) & @intFromBool(mark[variable] != epoch);
}

/// Slides every live span of `words` below `top` to the front, keeping
/// their order, and returns the new top. Owner `o`'s span is
/// `words[start[o]..][0..len[o]]`, live when `live_a[o]` or `live_b[o]` is
/// nonzero. Each live span's first word is parked in `first_word` and its
/// slot tagged with `o`, so one forward sweep finds every span among the
/// dead words. O(top + n).
fn compact(words: []u32, top: usize, start: []u32, len: []const u32, live_a: []const u32, live_b: []const u32, first_word: []u32) usize {
    for (start, len, 0..) |at, count, owner| {
        if (count == 0 or (live_a[owner] == 0 and live_b[owner] == 0)) continue;
        first_word[owner] = words[at];
        words[at] = span_tag | @as(u32, @intCast(owner));
    }
    var to: usize = 0;
    var from: usize = 0;
    while (from < top) {
        if (words[from] & span_tag == 0) {
            from += 1;
            continue;
        }
        const owner = words[from] & ~span_tag;
        const count = len[owner];
        words[to] = first_word[owner];
        @memmove(words[to + 1 ..][0 .. count - 1], words[from + 1 ..][0 .. count - 1]);
        start[owner] = @intCast(to);
        to += count;
        from += count;
    }
    assert(to <= top);
    return to;
}

/// Whether `first` and `second` have equal variable and element lists, as
/// sets. Both lists are already pruned of the new element's members.
fn sameLists(lists: Lists, mark: []u32, epoch: *u32, first: u32, second: u32) bool {
    assert(first != second);
    if (lists.adjacency_len[first] != lists.adjacency_len[second]) return false;
    if (lists.element_len[first] != lists.element_len[second]) return false;
    inline for (.{ "adjacency", "elements" }, .{ "adjacency_start", "element_start" }, .{ "adjacency_len", "element_len" }) |words, starts, lens| {
        epoch.* += 1;
        const all = @field(lists, words);
        const at = @field(lists, starts);
        const count = @field(lists, lens);
        for (all[at[first]..][0..count[first]]) |entry| mark[entry] = epoch.*;
        for (all[at[second]..][0..count[second]]) |entry| if (mark[entry] != epoch.*) return false;
    }
    return true;
}

/// Asserts that `elimination` names every column once.
fn assertPermutation(elimination: []const u32) void {
    var sum: u64 = 0;
    for (elimination) |column| {
        assert(column < elimination.len);
        sum += column;
    }
    assert(sum == @as(u64, elimination.len) * (elimination.len - 1) / 2);
}

// ---- tests ----

const testing = std.testing;

/// A pattern with entry (row, column) wherever `has(row, column)` holds, for `n` columns.
fn patternOf(gpa: Allocator, n: u32, context: anytype, comptime has: fn (@TypeOf(context), usize, usize) bool) !struct { column_starts: []u32, rows: []u32 } {
    var count: u32 = 0;
    for (0..n) |column| for (0..n) |row| {
        count += @intFromBool(has(context, row, column));
    };
    const column_starts = try gpa.alloc(u32, n + 1);
    errdefer gpa.free(column_starts);
    const rows = try gpa.alloc(u32, count);
    count = 0;
    for (0..n) |column| {
        column_starts[column] = count;
        for (0..n) |row| if (has(context, row, column)) {
            rows[count] = @intCast(row);
            count += 1;
        };
    }
    column_starts[n] = count;
    return .{ .column_starts = column_starts, .rows = rows };
}

fn expectPermutation(elimination: []const u32) !void {
    var seen: [400]bool = @splat(false);
    for (elimination) |column| {
        try testing.expect(!seen[column]);
        seen[column] = true;
    }
}

test order {
    // Oracle: the permutation property on random patterns, sparse and dense (every
    // column once); and an arrow whose hub is node 0, where minimum degree takes the
    // spokes (degree 1) while the hub's degree is above theirs, so the hub goes in the
    // last two steps.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xa3d);
    const random = prng.random();
    for (1..60) |size| {
        var present: [60 * 60]bool = undefined;
        for (&present, 0..) |*entry, at| entry.* = at % 61 == 0 or random.float(f64) < @as(f64, if (size % 4 == 0) 0.4 else 0.06);
        const Random = struct {
            fn has(drawn: *const [60 * 60]bool, row: usize, column: usize) bool {
                return row == column or drawn[column * 60 + row];
            }
        };
        const pattern = try patternOf(gpa, @intCast(size), &present, Random.has);
        defer gpa.free(pattern.column_starts);
        defer gpa.free(pattern.rows);
        var elimination: [60]u32 = undefined;
        _ = try order(gpa, pattern.column_starts, pattern.rows, elimination[0..size]);
        try expectPermutation(elimination[0..size]);
    }

    const Arrow = struct {
        fn has(_: void, row: usize, column: usize) bool {
            return row == column or row == 0 or column == 0;
        }
    };
    const arrow = try patternOf(gpa, 9, {}, Arrow.has);
    defer gpa.free(arrow.column_starts);
    defer gpa.free(arrow.rows);
    var elimination: [9]u32 = undefined;
    _ = try order(gpa, arrow.column_starts, arrow.rows, &elimination);
    try expectPermutation(&elimination);
    try testing.expect(std.mem.indexOfScalar(u32, &elimination, 0).? >= 7);
}

test "a row dense enough to join every front is ordered last" {
    // Oracle: the rule the ordering states. A chain of 400 whose node 7 also touches
    // every other node: node 7's degree, 399, is past max(16, 10 sqrt(400)) = 200, so it
    // leaves the graph and is eliminated last.
    const gpa = testing.allocator;
    const ChainWithRail = struct {
        fn has(_: void, row: usize, column: usize) bool {
            return row + 1 == column or column + 1 == row or row == column or row == 7 or column == 7;
        }
    };
    const pattern = try patternOf(gpa, 400, {}, ChainWithRail.has);
    defer gpa.free(pattern.column_starts);
    defer gpa.free(pattern.rows);
    var elimination: [400]u32 = undefined;
    _ = try order(gpa, pattern.column_starts, pattern.rows, &elimination);
    try expectPermutation(&elimination);
    try testing.expectEqual(@as(u32, 7), elimination[399]);
}
