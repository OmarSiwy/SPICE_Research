#!/usr/bin/env bash
# judge.sh: run in a throwaway worktree of the commit to be judged. Patches circuit-spice so that it asks for a forecast on every
# run, says on standard error what it told (TOLD, ROUNDS) and what the spine took (TOOK, REGION), and does it with threads= given too.
# Then: zig build programs -Dmodels=all. Never commit what it changes.
set -e
python3 - <<'E'
def ed(p,*rs):
    s=open(p).read()
    for a,b in rs:
        assert s.count(a)==1,(p,a[:100],s.count(a)); s=s.replace(a,b)
    open(p,'w').write(s)
ed('tools/spice.zig',("const told_from = 2;","const told_from = 0;"),("    var calibration = advise.borrowed;","    var calibration = (circuit_core.calibrationIn(init, null) catch null) orelse advise.borrowed;"),(".hardware = .{ .cpu = \"not asked\", .cores = exec.coresAllowed(io) }",".hardware = try advise.hardwareNow(gpa, arena, io)"),("if (arguments.threads == null and job.session.queries.len != 0) {","if (job.session.queries.len != 0) {\n            job.session.overrides.threads = arguments.threads;"),
('                    try writer.print("between {f}','                    std.debug.print("TOLD {e} {e} {e} {d} {d} {s}\\n", .{ pick.seconds.low * runs, pick.seconds.middle * runs, pick.seconds.high * runs, threads, job.session.queries.len, if (known.measuredHere()) "here" else "borrowed" });\n                    for (pick.queries) |one| if (one.forecast) |forecast| std.debug.print("ROUNDS {t} {e} {e} {e} {s}\\n", .{ one.extent.?, forecast.rounds.steps.middle, forecast.rounds.iterations.middle, forecast.habits.awake.middle, @tagName(one.plan.what.bypass) });\n                    try writer.print("between {f}'))
ed('src/text/control/root.zig',("                    const report = try run.run(gpa, passing.allocator(), io, pool, &ledger, job.session);\n",'                    const clocked: std.Io.Timestamp = .now(io, .awake);\n                    const report = try run.run(gpa, passing.allocator(), io, pool, &ledger, job.session);\n                    std.debug.print("TOOK {d} {t} steps {d} {d} iterations {d} evaluated {d}\\n", .{ clocked.durationTo(.now(io, .awake)).nanoseconds, report.statuses[0], report.steps[0].accepted, report.steps[0].rejected, report.steps[0].iterations, report.steps[0].evaluations });\n                    for (std.enums.values(probe.Region)) |region| if (ledger.totals(.from(0), region).nanoseconds > 0) std.debug.print("REGION {t} {d}\\n", .{ region, ledger.totals(.from(0), region).nanoseconds });\n'))
E
