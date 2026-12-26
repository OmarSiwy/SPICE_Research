#!/bin/bash
# release.sh <gate's log> <logs folder>   what merge.sh does behind its lock, for a gate that was green in every step and stopped at `hold` alone: the word it waited for has come, and the commit
# is the one that was tested. It refuses anything else. The folder is /tmp/gate.XXXXXX, whose `programs` the gate built.
set -eu
d=$(cd "$(dirname "$0")" && pwd); log=$1; logs=$2; cd /home/omare/Documents/Projects/Ongoing/SPICE_Research
[ ! -e "$d/hold" ] || { echo "still held: $(cat "$d/hold")"; exit 8; }
grep -q '^held, not pushed' "$log" && grep -q '^ok hotpath' "$log" && ! grep -q '^FAILED' "$log" || { echo "that gate did not end at the lock alone"; exit 1; }
commit=$(git rev-parse main); [ "$commit" = "$(git -C "$d/../cc-gate" rev-parse HEAD)" ] || { echo "main is not what the gate had in hand"; exit 2; }
git fetch -q github; git merge-base --is-ancestor github/main "$commit" || { echo "github/main has moved"; exit 3; }
tail=$(sed -n '/^git push -q github "\$commit/,$p' "$d/merge.sh"); [ -n "$tail" ] || exit 4
eval "$tail"
