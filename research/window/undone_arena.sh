#!/bin/sh
# What put page faults into every run of the hot-path program at 10aa28e: its transient's one arena, or not? The program
# of that commit, and the same with every plane of the transient's batch in an allocation of its own (as before the
# arena), each run six times with glibc's defaults and again with trimming off. Faults a run, one line a program.
# Usage: undone_arena.sh, from a checkout that can fetch from its origin. Counts only; any machine.
set -eu
here=$(git rev-parse --show-toplevel); commit=10aa28edb55cc0c427095952959def8f753e16fc; work=$(mktemp -d)
git cat-file -e "$commit^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "$commit"
git worktree add -q --detach "$work/tree" "$commit"
cd "$work/tree"
make_program() {
  python3 -m ziglang build hotpath -- /dev/null >/dev/null 2>&1 || true   # the gate's verdict is not asked, its program is
  cp "$(ls -t .zig-cache/o/*/circuit-core-hotpath | head -1)" "$work/$1"
}
make_program arena
python3 - <<'P'
path = "src/analysis/tran.zig"
text = open(path).read()
assert text.count("arena: std.heap.ArenaAllocator,") == 1 and text.count("self.arena = .init(gpa);") == 1
text = text.replace("arena: std.heap.ArenaAllocator,", "arena: Apart,")
text += '''
/// Every request an allocation of its own, all freed together.
const Apart = struct {
    gpa: Allocator,
    made: std.ArrayList(struct { bytes: []u8, alignment: std.mem.Alignment }) = .empty,
    fn init(gpa: Allocator) Apart {
        return .{ .gpa = gpa };
    }
    fn deinit(apart: *Apart) void {
        for (apart.made.items) |one| apart.gpa.rawFree(one.bytes, one.alignment, 0);
        apart.made.deinit(apart.gpa);
    }
    fn allocator(apart: *Apart) Allocator {
        return .{ .ptr = apart, .vtable = &.{ .alloc = alloc, .resize = Allocator.noResize, .remap = Allocator.noRemap, .free = Allocator.noFree } };
    }
    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
        const apart: *Apart = @ptrCast(@alignCast(context));
        apart.made.ensureUnusedCapacity(apart.gpa, 1) catch return null;
        const at = apart.gpa.rawAlloc(len, alignment, 0) orelse return null;
        apart.made.appendAssumeCapacity(.{ .bytes = at[0..len], .alignment = alignment });
        return at;
    }
};
'''
open(path, "w").write(text)
P
make_program apart
cmp -s "$work/arena" "$work/apart" && { echo "the same program twice"; exit 1; }
for circuit in chain wired mesh sram ring ripple; do for program in arena apart; do for trim in default never; do
  [ $trim = never ] && export MALLOC_TRIM_THRESHOLD_=1000000000 MALLOC_MMAP_THRESHOLD_=1000000000 || unset MALLOC_TRIM_THRESHOLD_ MALLOC_MMAP_THRESHOLD_
  printf '%-7s %-6s trimming %-8s' $circuit $program $trim
  "$work/$program" $circuit tran repeats=6 | sed -E 's/.* allocations=([0-9]+) faults=([0-9]+) hash=(.*)/\2/' | tr '\n' ' '; echo
done; done; done
git -C "$here" worktree remove --force "$work/tree"
