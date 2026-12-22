#!/bin/bash
# Builds the testbed, runs $COMMAND in research/testbed, and prints every file of research/ it made or changed as one
# packed block, which build/remote.sh unpacks: the log is the only way out that needs no download.
make -s || exit 1
echo "=== command: $COMMAND"
bash -c "$COMMAND"
code=$?
echo "=== exit $code"
cd ../..
git status --porcelain --untracked-files=all -- research | cut -c4- | tr -d '"' | while read -r file; do
  [ -f "$file" ] && [ "$(stat -c %s "$file")" -lt 5000000 ] && echo "$file"
done > /tmp/records
if [ -s /tmp/records ]; then
  echo "=== records"
  tar cz -T /tmp/records | base64 -w 180
  echo "=== end of records"
fi
exit $code
