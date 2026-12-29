#!/bin/bash
# leaving.sh <words of vs-driver> [leave=<pieces>]   the trial's driver, a piece out as a word
words=(); for word in "$@"; do case $word in leave=*) export LEAVE=${word#leave=};; *) words+=("$word");; esac; done
exec "$TRIAL/bin/vs-driver" "${words[@]}"
