cd /home/claude/work/cc-window; W=/home/claude/work/window-scratch
for p in rtnew replaytime; do echo "# $p"; python3 -B research/replay/times.py $W/$p/zig-out/release/bin/window-memory $W/decks turns=9 sram_10k ring_10k tran_chain_10k; done
echo "# rtnew"; python3 -B research/replay/times.py $W/rtnew/zig-out/release/bin/window-memory $W/decks turns=9 logic_100 sampler_100 sram_100 ring_100
