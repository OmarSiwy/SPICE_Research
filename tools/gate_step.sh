#!/bin/bash
# Runs one gate command for .github/workflows/gate.yml. A failure's last lines
# become an annotation, which GitHub's API serves without the log.
out=$(mktemp)
"$@" > "$out" 2>&1
code=$?
tail -n 200 "$out"
if [ "$code" -ne 0 ]; then
    text=$(tail -c 3500 "$out" | sed 's/%/%25/g' | awk '{ printf "%s%%0A", $0 }')
    echo "::error title=exit $code::$text"
fi
exit "$code"
