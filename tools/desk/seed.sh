#!/bin/bash
# seed.sh   keeps the compiled models of the shared cache beside it, by hard links and without the programs (slim.sh): run by merge.sh behind every push, so that own-cache.sh
#           and gc.sh give back what costs 15 minutes of 16 cores.
set -eu
d=$(cd "$(dirname "$0")" && pwd); cache=/home/omare/Documents/Projects/Ongoing/SPICE_Research/.zig-cache; seed=$d/../zig-seed
rm -rf "$seed.new"; mkdir -p "$seed.new"
# The entries first: each names outputs that were whole before it was written, so none of the copy names one that is missing.
for part in h z; do [ ! -e "$cache/$part" ] || cp -a "$cache/$part" "$seed.new/"; done
cp -al "$cache/o" "$seed.new/"
"$d/slim.sh" "$seed.new"
rm -rf "$seed"; mv "$seed.new" "$seed"; du -s --block-size=1G "$seed" | cut -f1 | sed 's/$/ GB kept/'
