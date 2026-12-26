#!/bin/bash
# links.sh   `programs` lays one program of 325 MB down under five names: the four copies become hard links. 25 GB on 26 December, when the disk was full during a gate.
d=$(cd "$(dirname "$0")/.." && pwd)
find "$d/bin" "$d/baseline" /tmp/claude-"$(id -u)" -xdev -type f -name circuit-spice -size +100M 2>/dev/null | while read -r one; do
  for name in circuit-core circuit-core-bench circuit-core-calibrate circuit-core-hotpath; do
    other=$(dirname "$one")/$name
    [ ! -f "$other" ] || [ "$other" -ef "$one" ] || ! cmp -s "$other" "$one" || ln -f "$one" "$other"
  done
done
