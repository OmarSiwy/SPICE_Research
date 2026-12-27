#!/bin/bash
# slim.sh <cache> [<minutes>]   takes the finished programs older than that (0) out of a Zig cache, with their entries in `h`, or a build that hits one ends with FileNotFound. On 26 December
# 138 GB were forty generations of `suites` and `circuit-core`, held in every helper's cache by hard links, and the disk stood at 6; one generation of models, a quarter of an hour of the
# machine, is some 10. A program is known by the models' library that its entry names; it is linked anew in two minutes. `vera`, the kernels' generators (`shape_*`) and what builds the build stay.
# A large program without a model in it (the test programs `solver` and `kernel`) stays as well: its entry does not name the library, so the entry would stay, and Zig never makes the file again.
set -eu
cd "$1"; old=(); [ "${2:-0}" = 0 ] || old=(-mmin "+$2")
(cd h; find . -maxdepth 1 -type f "${old[@]}" -print0 | { xargs -0 -r grep -la 'libvera_models' || true; } | xargs -r rm -f)
find o -type f -size +40M "${old[@]}" ! -name '*.a' ! -name '*.o' ! -name '*.zig' ! -name vera ! -name 'shape_*' ! -name configurer ! -name maker -print0 | { xargs -0 -r grep -laE 'vera_(bsim4va|diode)' || true; } | xargs -r rm -f
