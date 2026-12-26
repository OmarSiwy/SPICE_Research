#!/bin/bash
# tree.sh <command>   runs it with the worktree it stands in seen at /tmp/spice-tree. Zig writes the absolute path of a file that a build step
#                     reads into that step's key, so each worktree generated, and then compiled, all 291 models for itself: 4,881 objects
#                     on 25 December, up to an hour a build. With one path for all they are compiled once: 847 s, then 103 from another worktree.
mkdir -p /tmp/spice-tree
exec unshare -rm sh -c 'mount --bind "$PWD" /tmp/spice-tree && cd /tmp/spice-tree && exec "$@"' sh "$@"
