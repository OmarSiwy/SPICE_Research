#!/bin/bash
# seed.sh   keeps what the shared cache holds now beside it, by hard links: run it after `tree.sh ... build check -Dmodels=all` in an emptied cache,
#           so that gc.sh gives the compiled models back (15 minutes of 16 cores) whenever it empties the cache. Again when VerA's pin moves.
set -eu
cache=/home/omare/Documents/Projects/Ongoing/SPICE_Research/.zig-cache; seed=${cache%/*}/../spice-work/claude/work/zig-seed
rm -rf "$seed.new"; mkdir -p "$seed.new"
# The manifests first: each names outputs that were whole before it was written, so none of the copy names one that is missing.
for part in h z; do [ ! -e "$cache/$part" ] || cp -a "$cache/$part" "$seed.new/"; done
cp -al "$cache/o" "$seed.new/"
rm -rf "$seed"; mv "$seed.new" "$seed"; du -s --block-size=1G "$seed" | cut -f1 | sed 's/$/ GB kept/'
