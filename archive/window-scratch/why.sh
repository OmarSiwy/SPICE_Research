#!/bin/bash
# why.sh: the error lines of the failed jobs of check/window
R=repos/OmarSiwy/SPICE_Research; id=$(gh api "$R/actions/runs?branch=check/window&per_page=1" --jq '.workflow_runs[0].id'); for j in $(gh api "$R/actions/runs/$id/jobs?per_page=50" --jq '.jobs[]|select(.conclusion=="failure")|.id' | head -${1:-1}); do gh api "$R/actions/jobs/$j/logs" | cut -c30- | grep -E "error:|failed|expected|actual|\.zig:[0-9]+.*test\." | cut -c1-240 | head -30; done
