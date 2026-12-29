//! Which parts of a circuit are equal at all times: a circuit and what else tells its nodes and elements apart in; per node and per element the first of its
//! class out, or nothing where too little would go. Two nodes stay in one class while each sees equal elements at equal terminals whose other ends are in
//! equal classes: the coarsest equitable partition of the graph of nodes and elements, by a work list (a split class goes back on it but for its largest
//! part, for what a vertex sees of the whole is known). Every node of a class then has the same equation in the classes' volts, so volts that begin equal
//! stay so. That holds of a balance that would not last as well: the halves of a latch are alike, and as one they are an inverter tied to itself. So of two equal
//! nodes on one loop of devices one gets a mark that tells it from its like, until no loop has two.
//! Cites: Paige and Tarjan, SIAM J. Comput. 16(6), 1987; Tognazzi et al. 2018 (differential equivalence); Stewart, Golubitsky and Pivato 2003; docs/DECISIONS.md FO1.
//!
//! Contents:
//! - `pub const Colours = struct`: what tells nodes and elements apart beside the wiring.
//! - `pub const Column = struct`: one terminal of a table.
//! - `pub const Graph = struct`: nodes and elements, and who is at whom.
//!     - `pub fn init(memory: Allocator, columns: []const Column, nodes: u32, elements: usize) Allocator.Error!Graph`
//!     - `pub fn vertices(graph: Graph) u32`, `pub fn isElement(graph: Graph, vertex: u32) bool`
//!     - `pub fn at(graph: Graph, vertex: usize) []const u32`, `pub fn labels(graph: Graph, vertex: usize) []const u8`
//! - `pub fn of(gpa: Allocator, circuit: *const Circuit, colours: Colours, most: u32) Allocator.Error!?[]u32`
//! - `pub fn columnsOf(memory: Allocator, circuit: *const Circuit) Allocator.Error![]const Column`: a circuit's elements as `Graph` reads them.
//! - `pub fn mix(bits: u64) u64`: a colour from bits.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const NodeId = core.circuit.NodeId;
const Circuit = core.circuit.Circuit;

/// Per node and per element (as `core.quotient.Classes` lists them) a colour: two of different ones are never equal. Where nobody reads the current of a source
/// (`sums` false), a node that one holds against ground is known: its own equation says that current alone, so what hangs on it tells it from no other.
pub const Colours = struct { nodes: []u64, elements: []const u64, sums: bool };

/// One terminal of every element of a table: the node it is on.
pub const Column = struct { first_element: u32, label: u8, nodes: []const NodeId };

/// The nodes, ground behind them, and then the elements as one table of vertices; an edge is a terminal, listed at both its ends. The edges of an element
/// stand in the order of its terminals.
pub const Graph = struct {
    nodes: u32,
    first: []u32,
    to: []u32,
    /// The terminal: none of a resistor or a capacitor is another than its other one.
    label: []u8,

    /// The graph of `columns`, in `memory`. Errors: `OutOfMemory`.
    pub fn init(memory: Allocator, columns: []const Column, nodes: u32, elements: usize) Allocator.Error!Graph {
        const first = try memory.alloc(u32, @as(usize, nodes) + elements + 3);
        @memset(first, 0);
        for (columns) |column| for (column.nodes, nodes + 1 + column.first_element..) |node, element| {
            first[vertexOf(node, nodes) + 2] += 1;
            first[element + 2] += 1;
        };
        for (first[1..], first[0 .. first.len - 1]) |*sum, before| sum.* += before;
        const to = try memory.alloc(u32, first[first.len - 1]);
        const label = try memory.alloc(u8, to.len);
        for (columns) |column| for (column.nodes, nodes + 1 + column.first_element..) |node, element| {
            const own = vertexOf(node, nodes);
            for ([_]usize{ own, element }, [_]usize{ element, own }) |from, other| {
                to[first[from + 1]], label[first[from + 1]] = .{ @intCast(other), column.label };
                first[from + 1] += 1;
            }
        };
        return .{ .nodes = nodes, .first = first[0 .. first.len - 1], .to = to, .label = label };
    }

    /// Nodes, ground and elements.
    pub fn vertices(graph: Graph) u32 {
        return @intCast(graph.first.len - 1);
    }

    /// The vertices at the terminals of `vertex`, an element, or the elements on it.
    pub fn at(graph: Graph, vertex: usize) []const u32 {
        return graph.to[graph.first[vertex]..graph.first[vertex + 1]];
    }

    /// Beside each of `at` the terminal it is by.
    pub fn labels(graph: Graph, vertex: usize) []const u8 {
        return graph.label[graph.first[vertex]..graph.first[vertex + 1]];
    }

    /// Whether `vertex` stands behind ground.
    pub fn isElement(graph: Graph, vertex: u32) bool {
        return vertex > graph.nodes;
    }
};

/// Loops are marked in so many turns at the most. A turn refines anew; what needs more is no array of equal parts.
const turns_max = 16;

/// What a vertex has seen, or is before it has seen anything.
const Seen = struct {
    mark: u64,
    vertex: u32,

    fn isLess(_: void, a: Seen, b: Seen) bool {
        return a.mark < b.mark;
    }
};

/// The classes: each a stretch of `order`.
const Partition = struct {
    order: []u32,
    /// Per vertex where it stands in `order`, its class, and what it has seen of the class that is asked.
    place: []u32,
    class_of: []u32,
    mark: []u64,
    /// Per class its stretch, how many of it saw something, and whether it waits in `list`.
    from: []u32,
    len: []u32,
    hit: []u32,
    is_listed: []bool,
    list: []u32,
    touched: []u32,
    heads: []u32,
    seen: []Seen,
    count: u32,
    waiting: u32,
    /// Classes of elements.
    elements: u32,

    fn init(memory: Allocator, vertices: u32) Allocator.Error!Partition {
        var classes: Partition = undefined;
        inline for (.{ "order", "place", "class_of", "from", "len", "hit", "list", "touched", "heads", "mark", "is_listed", "seen" }) |name| {
            const list = &@field(classes, name);
            list.* = try memory.alloc(std.meta.Elem(@TypeOf(list.*)), vertices);
        }
        return classes;
    }

    /// Refines from the classes of `kinds` until every two of one class see the same. False once there are over `most` classes of elements.
    fn refine(classes: *Partition, graph: Graph, kinds: []const u64, is_known: []const bool, most: u32) bool {
        for (classes.seen, kinds, 0..) |*one, kind, vertex| one.* = .{ .mark = kind, .vertex = @intCast(vertex) };
        std.mem.sortUnstable(Seen, classes.seen, {}, Seen.isLess);
        classes.count = 0;
        classes.waiting = 0;
        classes.elements = 0;
        @memset(classes.mark, 0);
        for (classes.seen, 0..) |one, index| {
            if (index == 0 or one.mark != classes.seen[index - 1].mark) classes.open(graph, @intCast(index), one.vertex);
            const own = classes.count - 1;
            classes.order[index], classes.place[one.vertex], classes.class_of[one.vertex] = .{ one.vertex, @intCast(index), own };
            classes.len[own] += 1;
        }
        for (0..classes.count) |class| classes.push(@intCast(class));
        while (classes.waiting > 0) {
            if (classes.elements > most) return false;
            classes.waiting -= 1;
            const by = classes.list[classes.waiting];
            classes.is_listed[by] = false;
            classes.split(graph, is_known, by);
        }
        return classes.elements <= most;
    }

    /// Opens a class, still empty, whose stretch begins at `from`; `member` says what it is of.
    fn open(classes: *Partition, graph: Graph, from: u32, member: u32) void {
        const own = classes.count;
        classes.from[own], classes.len[own], classes.hit[own], classes.is_listed[own] = .{ from, 0, 0, false };
        classes.count += 1;
        classes.elements += @intFromBool(graph.isElement(member));
    }

    fn push(classes: *Partition, class: u32) void {
        assert(!classes.is_listed[class]);
        classes.is_listed[class] = true;
        classes.list[classes.waiting] = class;
        classes.waiting += 1;
    }

    /// Parts every class by what its members see of class `by`.
    fn split(classes: *Partition, graph: Graph, is_known: []const bool, by: u32) void {
        var touched: u32 = 0;
        for (classes.order[classes.from[by]..][0..classes.len[by]]) |vertex| {
            for (graph.at(vertex), graph.labels(vertex)) |other, label| {
                if (classes.len[classes.class_of[other]] == 1 or is_known[other]) continue; // alone already, or nobody asks
                if (classes.mark[other] == 0) {
                    classes.touched[touched] = other;
                    touched += 1;
                }
                classes.mark[other] +%= mix(@as(u64, label) + 1) | 1;
            }
        }
        // Who saw something goes to the end of its class.
        var heads: u32 = 0;
        for (classes.touched[0..touched]) |vertex| {
            const own = classes.class_of[vertex];
            if (classes.hit[own] == 0) {
                classes.heads[heads] = own;
                heads += 1;
            }
            classes.hit[own] += 1;
            const last = classes.from[own] + classes.len[own] - classes.hit[own];
            const other = classes.order[last];
            const place = classes.place[vertex];
            classes.order[last], classes.order[place] = .{ vertex, other };
            classes.place[vertex], classes.place[other] = .{ last, place };
        }
        for (classes.heads[0..heads]) |class| classes.cut(graph, class);
    }

    /// Cuts `class`, whose last `hit` members saw something, into those that saw the same.
    fn cut(classes: *Partition, graph: Graph, class: u32) void {
        const some = classes.hit[class];
        const rest = classes.len[class] - some;
        const at = classes.from[class] + rest;
        classes.hit[class] = 0;
        const seen = classes.seen[0..some];
        var is_even = true;
        for (seen, classes.order[at..][0..some]) |*one, vertex| {
            one.* = .{ .mark = classes.mark[vertex], .vertex = vertex };
            classes.mark[vertex] = 0;
            is_even = is_even and one.mark == seen[0].mark;
        }
        if (is_even and rest == 0) return;
        if (!is_even) {
            std.mem.sortUnstable(Seen, seen, {}, Seen.isLess);
            for (seen, at..) |one, index| classes.order[index], classes.place[one.vertex] = .{ one.vertex, @intCast(index) };
        }
        // The first part keeps the class's number: who saw nothing, or else the first that saw the same.
        const before = classes.count;
        var most = class;
        var length: u32 = 0;
        for (seen, 0..) |one, index| {
            const is_new = index == 0 and rest > 0 or index > 0 and one.mark != seen[index - 1].mark;
            if (is_new) {
                if (classes.count == before) classes.len[class] = rest + length;
                classes.open(graph, @intCast(at + index), one.vertex);
            }
            length += 1;
            if (classes.count == before) continue;
            const own = classes.count - 1;
            classes.class_of[one.vertex] = own;
            classes.len[own] += 1;
        }
        for (before..classes.count) |own| if (classes.len[own] > classes.len[most]) {
            most = @intCast(own);
        };
        // What is seen of all parts but one says what is seen of that one, if the whole has been asked.
        const was_listed = classes.is_listed[class];
        for (before..classes.count) |own| if (was_listed or own != most) classes.push(@intCast(own));
        if (!was_listed and most != class) classes.push(class);
    }
};

/// Per element of `circuit`, its sources first, then its resistors, its capacitors to ground and between nodes and its instances batch by batch, the row in
/// its own table or batch of the first of its class; behind them per node the first of its own. Null where over `most` elements would be left. `colours.nodes` is written over. The caller owns the result. Errors: `OutOfMemory`.
pub fn of(gpa: Allocator, circuit: *const Circuit, colours: Colours, most: u32) Allocator.Error!?[]u32 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();
    const nodes = circuit.nodeCount();
    assert(colours.nodes.len == nodes and colours.elements.len == core.quotient.elementCount(circuit));
    const kinds = try memory.alloc(u64, @as(usize, nodes) + 1 + colours.elements.len);
    kindsOf(circuit, colours.elements, kinds[nodes + 1 ..]);
    const is_known = try memory.alloc(bool, kinds.len);
    @memset(is_known, false);
    const sources = circuit.voltage_sources;
    if (!colours.sums) for (sources.plus, sources.minus, kinds[nodes + 1 ..][0..sources.plus.len]) |plus, minus, kind| if (plus == .none or minus == .none) {
        const node = if (plus == .none) minus else plus;
        is_known[node.index()] = true;
        colours.nodes[node.index()] = mix(colours.nodes[node.index()] +% mix(kind +% @intFromBool(plus == .none)));
    };
    const columns = try columnsOf(memory, circuit);
    if (try areUnlike(memory, columns, colours.nodes, kinds[nodes + 1 ..], is_known, most)) return null;
    const graph: Graph = try .init(memory, columns, nodes, colours.elements.len);
    var classes: Partition = try .init(memory, graph.vertices());
    for (0..turns_max) |_| {
        for (kinds[0..nodes], colours.nodes) |*kind, colour| kind.* = mix(colour +% 3);
        kinds[nodes] = mix(1);
        if (!classes.refine(graph, kinds, is_known, most)) return null;
        if (!try markLoops(memory, circuit, graph, &classes, colours.nodes)) break;
    } else return null;

    const out = try gpa.alloc(u32, colours.elements.len + nodes);
    errdefer gpa.free(out);
    const leader = classes.heads;
    @memset(leader[0..classes.count], std.math.maxInt(u32));
    for ([_]usize{ 0, nodes + 1 }, [_]usize{ nodes, graph.vertices() }, [_][]u32{ out[colours.elements.len..], out[0..colours.elements.len] }) |from, end, into| {
        for (from..end, into) |vertex, *first| {
            const own = &leader[classes.class_of[vertex]];
            if (own.* == std.math.maxInt(u32)) own.* = @intCast(vertex - from);
            first.* = own.*;
        }
    }
    // Per element its table's own row.
    var before: u32 = 0;
    const tables = [_]usize{ sources.volts.len, circuit.resistors.a.len, circuit.grounded_capacitors.node.len, circuit.coupling_capacitors.a.len };
    for (0..tables.len + circuit.batches.len) |table| {
        const count: u32 = @intCast(if (table < tables.len) tables[table] else circuit.batches[table - tables.len].instance_count);
        for (out[before..][0..count]) |*stand| stand.* -= before;
        before += count;
    }
    assert(before == colours.elements.len);
    return out;
}

/// Every terminal of every table, an element's in their order. In `memory`. Errors: `OutOfMemory`.
pub fn columnsOf(memory: Allocator, circuit: *const Circuit) Allocator.Error![]const Column {
    var count: usize = 7;
    for (circuit.batches) |batch| count += batch.terminal_count;
    var columns: std.ArrayList(Column) = try .initCapacity(memory, count);
    const sources = circuit.voltage_sources;
    const resistors = circuit.resistors;
    const coupling = circuit.coupling_capacitors;
    var next: u32 = 0;
    for ([_][]const NodeId{ sources.plus, sources.minus }, 0..) |ends, label| columns.appendAssumeCapacity(.{ .first_element = next, .label = @intCast(label), .nodes = ends });
    next += @intCast(sources.plus.len);
    for ([_][]const NodeId{ resistors.a, resistors.b }) |ends| columns.appendAssumeCapacity(.{ .first_element = next, .label = 0, .nodes = ends });
    next += @intCast(resistors.a.len);
    columns.appendAssumeCapacity(.{ .first_element = next, .label = 0, .nodes = circuit.grounded_capacitors.node });
    next += @intCast(circuit.grounded_capacitors.node.len);
    for ([_][]const NodeId{ coupling.a, coupling.b }) |ends| columns.appendAssumeCapacity(.{ .first_element = next, .label = 0, .nodes = ends });
    next += @intCast(coupling.a.len);
    for (circuit.batches) |batch| {
        for (0..batch.terminal_count) |terminal| columns.appendAssumeCapacity(.{ .first_element = next, .label = @intCast(terminal), .nodes = batch.terminal(@intCast(terminal)) });
        next += batch.instance_count;
    }
    assert(columns.items.len == count);
    return columns.items;
}

/// The finaliser of splitmix64: a colour from bits.
pub fn mix(bits: u64) u64 {
    var mixed = (bits ^ bits >> 30) *% 0xbf58_476d_1ce4_e5b9;
    mixed = (mixed ^ mixed >> 27) *% 0x94d0_49bb_1331_11eb;
    return mixed ^ mixed >> 31;
}

// ---- private ----

/// What each element is before anything is seen: its table, its values and its colour.
fn kindsOf(circuit: *const Circuit, colours: []const u64, kinds: []u64) void {
    var next: usize = 0;
    const sources = circuit.voltage_sources;
    for (sources.shapes, sources.parameter_starts, sources.volts) |shape, start, volts| {
        var kind = mix(8 + @as(u64, @backingInt(shape)));
        const count: usize = switch (shape) {
            .constant => 1,
            .step => 4,
            .pulse => 7,
            .sine, .exponential => 6,
            .pwl => 1 + 2 * @as(usize, @intFromFloat(sources.parameters[start])),
        };
        for (sources.parameters[start..][0..count]) |value| kind = mix(kind +% @as(u64, @bitCast(value)));
        kinds[next] = mix(kind +% @as(u64, @bitCast(volts)));
        next += 1;
    }
    for ([_][]const f64{ circuit.resistors.siemens, circuit.grounded_capacitors.farads, circuit.coupling_capacitors.farads }, 2..) |values, table| {
        for (values, kinds[next..][0..values.len]) |value, *kind| kind.* = mix(mix(table) +% @as(u64, @bitCast(value)));
        next += values.len;
    }
    for (circuit.batches, 0..) |batch, index| {
        for (batch.class_of, kinds[next..][0..batch.instance_count]) |class, *kind| kind.* = mix(mix(1 << 32 | @as(u64, index)) +% class);
        next += batch.instance_count;
    }
    assert(next == kinds.len);
    for (kinds, colours) |*kind, colour| if (colour != 0) {
        kind.* = mix(kind.* +% colour);
    };
}

/// Whether over `most` classes of elements are sure to be left, by a few rounds in which every node and element is told by all it sees at once: far cheaper than
/// the classes, and most circuits of unlike parts say so in three. Equal ones have equal colours, and as many colours as there are bits set are different.
/// Else `nodes` and `elements` are left with the colours they came to, from which the classes are nearer.
/// Scalar, for a node is read and written by its index.
fn areUnlike(memory: Allocator, columns: []const Column, nodes: []u64, elements: []u64, is_known: []const bool, most: u32) Allocator.Error!bool {
    const colours = try memory.alloc(u64, nodes.len + 1);
    @memcpy(colours[0..nodes.len], nodes);
    colours[nodes.len] = 1;
    const sums = try memory.alloc(u64, colours.len);
    const met = try memory.alloc(u64, std.math.ceilPowerOfTwoAssert(usize, elements.len / 2 + 1)); // over 32 bits a colour, so few share one
    var before: u64 = 0;
    while (true) {
        @memset(met, 0);
        for (elements) |colour| {
            met[colour / 64 & (met.len - 1)] |= @as(u64, 1) << @intCast(colour % 64);
        }
        var count: u64 = 0;
        for (met) |word| count += @popCount(word);
        if (count > most) return true;
        // A chain tells one more from its end with every round: not worth it.
        if (2 * count < 3 * before) break;
        before = count;
        @memset(sums, 0);
        for (columns) |column| for (column.nodes, elements[column.first_element..][0..column.nodes.len]) |node, colour| {
            sums[vertexOf(node, @intCast(nodes.len))] +%= mix(colour +% column.label);
        };
        for (colours[0..nodes.len], sums[0..nodes.len], is_known[0..nodes.len]) |*colour, sum, is| colour.* = if (is) colour.* else mix(colour.* +% sum);
        for (columns) |column| for (column.nodes, elements[column.first_element..][0..column.nodes.len]) |node, *colour| {
            colour.* +%= mix(colours[vertexOf(node, @intCast(nodes.len))] +% column.label);
        };
        for (elements) |*colour| colour.* = mix(colour.*);
    }
    @memcpy(nodes, colours[0..nodes.len]);
    return false;
}

fn vertexOf(node: NodeId, ground: u32) u32 {
    return if (node == .none) ground else node.index();
}

/// Marks in `colours` one node of every loop that has two of one class and a device in it, and returns whether there was any. A loop is a strong component of
/// who feels whom at rest, without the nodes that a source holds and those alone in their class: where equal parts part from each other, these stand still. So does a node to every two of its
/// equal branches, and what goes both ways there is cut: the cells of a column are no loop by their bit line. Which class is marked goes by its number, so that equal loops are marked alike.
fn markLoops(memory: Allocator, circuit: *const Circuit, graph: Graph, classes: *const Partition, colours: []u64) Allocator.Error!bool {
    var arena: std.heap.ArenaAllocator = .init(memory);
    defer arena.deinit();
    const scratch = arena.allocator();
    const still = try scratch.alloc(bool, @as(usize, graph.nodes) + 1);
    for (still, classes.class_of[0..still.len]) |*is, class| is.* = classes.len[class] == 1;
    const sources = circuit.voltage_sources;
    for (sources.plus, sources.minus) |plus, minus| if (plus == .none or minus == .none) {
        still[vertexOf(if (plus == .none) minus else plus, graph.nodes)] = true;
    };
    const branches = try branchesOf(scratch, graph, classes);
    var rows: std.ArrayList(core.UnknownId) = .empty;
    var columns: std.ArrayList(core.UnknownId) = .empty;
    const first_resistor = graph.nodes + 1 + sources.plus.len;
    for (first_resistor..first_resistor + circuit.resistors.a.len) |element| {
        const ends = graph.first[element];
        const one, const other = graph.to[ends..][0..2].*;
        if (still[one] or still[other] or branches[ends] or branches[ends + 1]) continue;
        try rows.appendSlice(scratch, &.{ .from(one), .from(other) });
        try columns.appendSlice(scratch, &.{ .from(other), .from(one) });
    }
    // What follows is of devices.
    const passive = rows.items.len;
    var next = graph.vertices();
    for (circuit.batches) |batch| next -= batch.instance_count;
    for (circuit.batches) |batch| {
        var buffer: [64]u64 = undefined;
        const feels = feelsOf(batch, &buffer);
        for (next..next + batch.instance_count) |element| {
            const ends = graph.first[element];
            const terminals = graph.at(element);
            for (terminals, feels, 0..) |one, felt, at| for (terminals, 0..) |other, by| {
                if (one == other or still[one] or still[other] or felt >> @intCast(by) & 1 == 0) continue;
                const both_ways = feels[by] >> @intCast(at) & 1 == 1;
                if (both_ways and (branches[ends + at] or branches[ends + by])) continue;
                try rows.append(scratch, .from(one));
                try columns.append(scratch, .from(other));
            };
        }
        next += batch.instance_count;
    }
    const empty: core.pattern.Ends = .{ .rows = &.{}, .columns = &.{} };
    const located = try core.pattern.locate(scratch, scratch, graph.nodes, .{ .{ .rows = rows.items, .columns = columns.items }, empty });
    const loops = try core.classes.stronglyConnected(scratch, located.pattern);
    const has_device = try scratch.alloc(bool, loops.count());
    @memset(has_device, false);
    for (rows.items[passive..], columns.items[passive..]) |row, column| if (loops.block_of[row.index()] == loops.block_of[column.index()]) {
        has_device[loops.block_of[row.index()]] = true;
    };
    var marked = false;
    // Per class the last loop it was met in, and its first node there.
    const met = try scratch.alloc([2]u32, classes.count);
    @memset(met, .{ std.math.maxInt(u32), 0 });
    for (has_device, 0..) |has, loop| if (has) {
        var least: u32 = std.math.maxInt(u32);
        for (loops.unknownsOf(@intCast(loop))) |node| {
            const class = classes.class_of[node];
            if (met[class][0] == loop) least = @min(least, class) else met[class] = .{ @intCast(loop), node };
        }
        if (least == std.math.maxInt(u32)) continue;
        const colour = &colours[met[least][1]];
        colour.* = mix(colour.* +% 0x6d61_726b);
        marked = true;
    };
    return marked;
}

/// Per edge whether, at its node, another element of the same class hangs by the same terminal and leads elsewhere.
fn branchesOf(memory: Allocator, graph: Graph, classes: *const Partition) Allocator.Error![]const bool {
    const out = try memory.alloc(bool, graph.to.len);
    @memset(out, false);
    // Per class and terminal the node it was last met at, the first element there, and whether another leads elsewhere.
    const Met = struct { node: u32 = std.math.maxInt(u32), element: u32 = 0, parts: bool = false };
    const first = try memory.alloc(u32, classes.count);
    var room: u32 = 0;
    for (first, 0..) |*place, class| {
        const member = classes.order[classes.from[class]];
        place.* = room;
        if (graph.isElement(member)) room += @intCast(graph.at(member).len);
    }
    const met = try memory.alloc(Met, room);
    @memset(met, .{});
    for (0..graph.nodes) |node| for ([_]bool{ false, true }) |writes| {
        for (graph.at(node), graph.labels(node)) |element, label| {
            const one = &met[first[classes.class_of[element]] + label];
            if (writes) {
                if (!one.parts) continue;
                for (graph.at(element), graph.first[element]..) |end, edge| if (end == node and graph.label[edge] == label) {
                    out[edge] = true;
                };
            } else if (one.node != node) one.* = .{ .node = @intCast(node), .element = element } else {
                one.parts = one.parts or !std.mem.eql(u32, graph.at(one.element), graph.at(element));
            }
        }
    };
    return out;
}

/// Per terminal of `batch` which of its terminals its currents at rest hang on, by a bit each, through its inner nodes too.
fn feelsOf(batch: core.circuit.Batch, buffer: *[64]u64) []const u64 {
    const rows = buffer[0 .. batch.terminal_count + batch.internal_count];
    device.dcPatternOf(batch, rows);
    for (0..rows.len) |_| {
        var changed = false;
        for (rows) |*row| {
            const before = row.*;
            var by = before;
            while (by != 0) : (by &= by - 1) row.* |= rows[@ctz(by)];
            changed = changed or row.* != before;
        }
        if (!changed) break;
    }
    return rows[0..batch.terminal_count];
}

// ---- tests ----

const testing = std.testing;

test "two nodes are one exactly where nothing they see tells them apart" {
    // Oracle: the definition, by rounds: every two nodes of one class are compared by all their neighbours, sorted, until no class parts. No list, no hash, no order. Circuits of a few values, drawn, each
    // joined out of up to four copies of one drawing, and some with one capacitor changed.
    const gpa = testing.allocator;
    var draw: std.Random.DefaultPrng = .init(0xf01d);
    const random = draw.random();
    var folds: usize = 0;
    for (0..300) |_| {
        const size = random.intRangeAtMost(u32, 2, 7);
        const count = random.intRangeAtMost(u32, 1, 4);
        const joints = random.intRangeAtMost(u32, size, 2 * size);
        var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = size * count, .resistors = 2 * joints * count, .capacitors = 2 * joints * count });
        errdefer builder.deinit();
        for (0..size * count) |_| _ = builder.node("");
        const seed = random.int(u64);
        const odd = random.uintLessThan(u32, 2 * joints * count);
        for (0..count) |copy| {
            var same: std.Random.DefaultPrng = .init(seed);
            const alike = same.random();
            for (0..joints) |joint| {
                const a = alike.uintLessThan(u32, size);
                const other = alike.uintAtMost(u32, size);
                const b: NodeId = if (other == size or other == a) .none else .from(copy * size + other);
                const value: f64 = @floatFromInt(1 + alike.uintLessThan(u32, 2));
                if (alike.boolean()) builder.resistor(.from(copy * size + a), b, value) else builder.capacitor(.from(copy * size + a), b, if (copy * joints + joint == odd) 7 else value);
            }
        }
        var circuit = try builder.finish();
        defer circuit.deinit();
        const nodes = circuit.nodeCount();
        const elements = core.quotient.elementCount(&circuit);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const colours: Colours = .{ .nodes = try arena.allocator().alloc(u64, nodes), .elements = try arena.allocator().alloc(u64, elements), .sums = true };
        @memset(colours.nodes, 0);
        @memset(@constCast(colours.elements), 0);
        const stands = (try of(arena.allocator(), &circuit, colours, elements)).?;
        const want = try byRounds(arena.allocator(), &circuit);
        for (0..nodes) |a| for (0..nodes) |b| try testing.expectEqual(want[a] == want[b], stands[elements + a] == stands[elements + b]);
        for (0..nodes) |node| folds += @intFromBool(stands[elements + node] != node);
    }
    // Enough of them had something to fold.
    try testing.expect(folds > 500);
}

/// Per node its class, by the definition.
fn byRounds(arena: Allocator, circuit: *const Circuit) ![]const usize {
    const nodes = circuit.nodeCount();
    var class_of = try arena.alloc(usize, nodes);
    @memset(class_of, 0);
    const lists = [_]struct { a: []const NodeId, b: ?[]const NodeId, values: []const f64 }{
        .{ .a = circuit.resistors.a, .b = circuit.resistors.b, .values = circuit.resistors.siemens },
        .{ .a = circuit.grounded_capacitors.node, .b = null, .values = circuit.grounded_capacitors.farads },
        .{ .a = circuit.coupling_capacitors.a, .b = circuit.coupling_capacitors.b, .values = circuit.coupling_capacitors.farads },
    };
    for (0..nodes + 1) |_| {
        const seen = try arena.alloc(std.ArrayList([3]f64), nodes);
        @memset(seen, .empty);
        for (lists, 0..) |list, table| for (list.a, list.values, 0..) |a, value, row| {
            const b: NodeId = if (list.b) |ends| ends[row] else .none;
            for ([_][2]NodeId{ .{ a, b }, .{ b, a } }) |ends| if (ends[0] != .none) {
                try seen[ends[0].index()].append(arena, .{ @floatFromInt(table), value, if (ends[1] == .none) -1 else @floatFromInt(class_of[ends[1].index()]) });
            };
        };
        for (seen) |list| std.mem.sort([3]f64, list.items, {}, struct {
            fn isLess(_: void, x: [3]f64, y: [3]f64) bool {
                return std.mem.order(f64, &x, &y) == .lt;
            }
        }.isLess);
        const next = try arena.alloc(usize, nodes);
        for (next, 0..) |*class, node| class.* = for (0..node) |before| {
            if (class_of[before] != class_of[node] or seen[before].items.len != seen[node].items.len) continue;
            for (seen[before].items, seen[node].items) |x, y| {
                if (!std.mem.eql(f64, &x, &y)) break;
            } else break before;
        } else node;
        class_of = next;
    }
    return class_of;
}
