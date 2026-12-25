#!/bin/bash
# decided.sh "<word>: <what>" "<result>" "<where>"   a decision made in a message, a line of docs/research/16-log.md at the same moment (the owner's
#                                                  word, 25 December, three times): into the newest table of the worktree it is called in, committed.
set -eu; cd "$(git rev-parse --show-toplevel)"; [ $# = 3 ]; f=docs/research/16-log.md
line="| $1 | $2 | $3 |" awk '{print} /^\|---/ && !done {print ENVIRON["line"]; done = 1}' "$f" > "$f.new" && mv "$f.new" "$f"
python3 docs/research/check.py; git commit -q -m "Log: ${1:0:90}" -- "$f"; git log -1 --format='%h %s'
