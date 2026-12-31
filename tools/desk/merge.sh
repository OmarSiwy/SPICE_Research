#!/bin/bash
# merge.sh <branch> "<message>"   the lead's one way into main: merges, refuses markers, stray files and headings that a merge
#                                 doubled, runs the gate (in ReleaseFast the roots with kernels; GitHub runs them all), then pushes. Stops at the first failure, the merge standing.
# merge.sh gate                   the checks, the gate and the push alone, on main as it is
set -euo pipefail
d=$(cd "$(dirname "$0")" && pwd); cd /home/omare/Documents/Projects/Ongoing/SPICE_Research
export PATH=/home/omare/Documents/Projects/Ongoing/spice-work/venv/bin:$PATH ZIG_LOCAL_CACHE_DIR=$PWD/.zig-cache NICE=0 CUDA_VISIBLE_DEVICES=0 # before every other build, and with the card
# Another session's new notes in this folder stop nothing; a changed file, or a new one where the gate builds, does.
dirt() { git status --porcelain -uno; git status --porcelain -- src tests bench tools build build.zig build.zig.zon models research; }
[ "$(git branch --show-current)" = main ] && [ -z "$(dirt)" ] || { echo "main is not clean:"; dirt | sort -u | head; exit 1; }
# A merge whose gate failed stands in the local main: it went along unseen with the next batch, which did not have it, on 26 December.
[ "$1" = gate ] || [ -z "$(git log --no-merges --format=%h origin/main..main --not "$1")" ] || { echo "main holds what is neither published nor in $1: git reset --keep github/main"; exit 1; }
[ "$1" = gate ] || { git log --no-merges --format='  %h %s' main.."$1" | cut -c1-140; git merge -q --no-ff "$1" -m "$2"; git diff --shortstat HEAD~1 -- src | sed 's/^/src:/'; }
! git grep -nE '^(<<<<<<<|>>>>>>>)( |$)' -- . || { echo "conflict markers"; exit 2; }
doubled=$(for f in $(git diff --name-only origin/main -- 'docs/*.md' '*.md'); do [ ! -e "$f" ] || { grep '^## ' "$f" || true; } | sort | uniq -d | sed "s|^|$f: |"; done)
[ -z "$doubled" ] || { echo "headings twice:"; echo "$doubled"; exit 3; }
# What GitHub said of the last main it finished: it runs every module's tests in ReleaseFast, this gate some. Red there for an hour on
# 25 December and nobody had looked.
gh run list --branch main --limit 12 --json headSha,conclusion -q '[.[]|select(.conclusion=="success" or .conclusion=="failure")][0]|"GitHub on main \(.headSha[0:8]): \(.conclusion)"' 2>/dev/null || true
python3 docs/research/check.py || { echo "the research record does not hold together"; exit 5; }
# A decision that is new since origin/main is found from the research record: some row or verdict names its code.
missing=$(git diff origin/main -- docs/DECISIONS.md | { grep -oP '^\+\*\*\K[A-Z]+[0-9]+(?=\.)' || true; } | sort -u | while read -r code; do
  git show origin/main:docs/DECISIONS.md | grep "^\*\*$code\." > /dev/null || grep -rqw "$code" docs/research --include='*.tsv' --include='*.md' --exclude-dir=sources || echo "$code"; done)
[ -z "$missing" ] || { echo "not in docs/research:" $missing; exit 6; }
# The suites with every model at every merge: a change of the core (a refusal, 24 December) broke a model outside the default build unseen.
# `together` runs side by side, for much of each is LLVM on one core; `alone` after it, for its checks read a clock and page faults.
together=("test" "test -Dprobe" "test-suites -Dmodels=all" "test-suites test-solver test-kernel test-assembly test-device test-run -Doptimize=ReleaseFast" "corpus and kits"); alone=("bench" "hotpath")
# Tests, documents and research alone move no program.
! git diff --quiet origin/main -- src build build.zig build.zig.zon models tools bench tests || { together=("test"); alone=(); }
# Every model, where what they are built of changed: the others build four of them.
git diff --quiet origin/main -- src/device/model/abi.zig src/device/model/contract.zig models build/models.zig build/shapes.zig build.zig.zon || models=1
# The gate builds in a worktree of its own: nobody edits there, whatever happens in the owner's folder meanwhile.
commit=$(git rev-parse main); tree=$(cd "$d/.." && pwd)/cc-gate
[ -d "$tree" ] || git worktree add -q --detach "$tree" "$commit"
git -C "$tree" checkout -q --detach -f "$commit"; git -C "$tree" clean -fdq; cd "$tree"
halted() { [ "$(tail -n 1 "$d/halts" 2>/dev/null | cut -d' ' -f2)" -ge "$begun" ] 2>/dev/null; }
void() { local left; left=$(grep '^FAIL' /tmp/gate.log | grep -v '^FAIL faults/'); if halted; then left=$(grep -v ': over [0-9]* s$' <<< "$left"); fi; [ -z "$left" ]; }
logs=$(mktemp -d /tmp/gate.XXXXXX)
# A step's own log, its line, and the last of it where it fails.
one() { local s name=$1; s=$(date +%s); shift; if "$@" > "$logs/$name" 2>&1; then echo "ok $name $(($(date +%s) - s)) s$(grep -h '^told ' "$logs/$name" | sed 's/^told /; /' | tr -d '\n')"; else tail -60 "$logs/$name"; echo "FAILED: $name"; return 4; fi; }
build() { "$d/busy.sh" python3 -m ziglang build -j12 $1; }
# The netlists whose answers are known, on every model, then the two open kits' own benches, a device each, and past them (NL21:
# capacitances, junctions in reverse, 125 degrees and the slow corner), against ngspice's kept answers. No verdict may get worse than the record's.
netlists() {
  local suite=/home/omare/Documents/Projects/Ongoing/spice-work/conformance/tests/netlist spice=$logs/programs/bin/circuit-spice kept=/home/omare/Documents/Projects/Ongoing/spice-work/kits-kept
  "$d/busy.sh" python3 -m ziglang build -j12 programs -Dmodels=all --prefix "$logs/programs" || return 1
  say() { "$@" > "$logs/last" 2>&1; local code=$?; cat "$logs/last"; [ $code = 0 ] && echo "told $(tail -1 "$logs/last" | cut -c1-60)"; return $code; }
  # A Monte Carlo as a user types it, without `threads=`: every other test names the threads, and on 25 December none saw that it took one.
  say "$d/busy.sh" python3 -I research/frontend/command.py "$spice" || return 1
  # 200 formulas and 200 whole decks nobody thought of, drawn by a fixed seed: they found five silent faults on 25 December.
  say "$d/busy.sh" python3 -I research/frontend/drawn.py "$spice" || return 1
  # Every kind of card in 1,548 spellings, against ngspice's kept answers: a new silent difference ends it. 3 s.
  [ ! -e research/frontend/spellings.py ] || say "$d/busy.sh" python3 -I research/frontend/spellings.py "$spice" || return 1
  say "$d/busy.sh" python3 -I research/frontend/corpus.py "$spice" "$suite" known=research/frontend/verdicts.tsv || return 1
  for kit in "sky130A $HOME/.ciel/sky130A" "gf180mcuD $HOME/.volare/gf180mcuD"; do set -- $kit
    say "$d/busy.sh" python3 -I research/frontend/kits.py "$spice" - "$2" kept="$kept/$1" known="research/frontend/kits-$1.tsv" || return 1
    say "$d/busy.sh" python3 -I research/frontend/beyond.py "$spice" - "$2" kept="$kept/$1" known="research/frontend/beyond-$1.tsv" || return 1
    # Every size that two bins of the kit share, against ngspice itself: 34 s and 0.3.
    say "$d/busy.sh" python3 -I research/frontend/edges.py "$spice" "$d/../ng47/oracle/ng/bin/ngspice" "$2" || return 1
  done
  # The ledger's 28 lines that need the command alone, 50 s: naming many coils took 40 times as long for ten merges, and nobody had asked. A line that moves by over half a
  # per cent, up or down, ends it: one that is meant is renewed by name in the branch (`ledger.py expect`).
  if [ -e research/cleanup/judge.py ]; then echo "$commit" > "$logs/programs/commit"
    say "$d/busy.sh" env BUSY_SLOT=0 python3 research/audit/ledger.py counts research/audit/baseline.json "$logs/programs" || return 1; fi
  # IHP's kit from its own files, its devices and sizes against ngspice with the kit's own models, compiled by openvaf-r: 9 s.
  [ ! -e research/frontend/ihp.py ] || say "$d/busy.sh" env IHP_SG13G2="$HOME/pdks/IHP-Open-PDK/ihp-sg13g2" OPENVAF="$d/../../../roots/openvaf-r/bin/openvaf-r" python3 research/frontend/ihp.py "$spice" /nix/store/mclawsglbgvysxshnl8rx09d1k7ld8bn-ngspice-45/bin/ngspice "$d/../ng47/oracle/ng/bin/ngspice" || return 1
}
# The first red step ends the others: their builds run in sessions of their own, named in `busy`.
stop() { for s in $(ls "$d/busy"); do [ "$(readlink "/proc/$s/cwd")" != "$tree" ] || pkill -TERM -s "$s" || true; done; }
one check build check
[ -z "${models-}" ] || one "check -Dmodels=all" build "check -Dmodels=all"   # once and first: five builds that all want the models hold their memory five times
python3 tools/check_style.py src tests bench tools build build.zig
for step in "${together[@]}"; do if [ "$step" = "corpus and kits" ]; then one "$step" netlists & else one "$step" build "$step" & fi; done
for _ in "${together[@]}"; do wait -n || { stop; wait || true; exit 4; }; done
for step in ${alone[@]+"${alone[@]}"}; do
  # The last step counts page faults, and on a full machine it repeated itself for half an hour (gates 149 to 151): new long jobs wait while it runs.
  if [ "$step" = hotpath ]; then for slot in 5 6 7 8 9 10 11; do ( exec 9> "$d/slots/$slot"; flock 9; while kill -0 $$ 2>/dev/null; do sleep 2; done ) & done; fi
  s=$(date +%s); passed=1; build "$step" > /tmp/gate.log 2>&1 || passed=0
  # Page faults alone: void while some process waited for memory (the kernel's own count, over 10 ms of it), for then pages are
  # taken from everybody; run again when it is quiet, ten times at most. In a quiet run they are a fault of ours, and it takes two.
  # A check over its time is void as well if a quiet run halted the step meanwhile (`halts`, timed.sh).
  tries=0; quiet=0; begun=$s
  while [ $passed = 0 ] && [ "$step" = hotpath ] && [ $tries -lt 10 ] && [ $quiet -lt 2 ] && void; do
    tries=$((tries + 1)); echo "again: $(grep -c '^FAIL' /tmp/gate.log) checks, page faults or halted"; begun=$(date +%s)
    for _ in $(seq 60); do grep -q '^some avg10=0.00' /proc/pressure/memory && break; sleep 5; done
    waited=$(grep -oP '^some.*total=\K[0-9]+' /proc/pressure/memory)
    build "$step" > /tmp/gate.log 2>&1 && passed=1
    [ $(($(grep -oP '^some.*total=\K[0-9]+' /proc/pressure/memory) - waited)) -gt 10000 ] || halted || quiet=$((quiet + 1))
  done
  [ $passed = 1 ] || { tail -60 /tmp/gate.log; echo "FAILED: $step"; exit 4; }
  echo "ok $step $(($(date +%s) - s)) s"
done
[ "$(git rev-parse HEAD)" = "$commit" ] && [ -z "$(git status --porcelain -uno)" ] || { echo "the gate's own tree changed"; exit 7; }
# `touch hold` keeps a gate that runs from pushing: a fault told of its batch while it ran.
[ ! -e "$d/hold" ] || { echo "held, not pushed: $(cat "$d/hold")"; exit 8; }
git push -q github "$commit:refs/heads/main" && git fetch -q origin && echo "pushed $(git log --oneline -1)"
# The command with every model, as pushed, is there for everybody: four agents had each built it for half an hour on 25 December.
# Under its commit it never changes, so a comparison that runs for an hour keeps its old side; main-all points at the newest. The last four stay.
if [ -x "$logs/programs/bin/circuit-spice" ]; then own="main-${commit:0:8}"; mkdir -p "$d/../bin/$own"; cp "$logs/programs/bin/circuit-spice" "$d/../bin/$own/"; echo "$commit" > "$d/../bin/$own/commit"
  ln -sfn "$own" "$d/../bin/main-all"; ls -dt "$d"/../bin/main-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f] | tail -n +5 | xargs -r rm -rf; fi
# And its compiled models, for own-cache.sh: after gate 140 the copy was old, and three agents compiled every model for a quarter of an hour each.
"$d/seed.sh" || true
rm -rf "$logs"
"$d/gc.sh" || true
