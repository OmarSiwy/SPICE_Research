# The comparison cases that research/vs-ngspice/logs/accuracy/ does not hold yet, on GitHub's runners.
# First try (22 Dec, 20:46 UTC) failed in every job: a fresh clone has no zig-pkg folder at its root for the link to point at.
B='mkdir -p ../../zig-pkg && cd ../vs-ngspice && { [ -e zig-pkg ] || ln -s ../../zig-pkg zig-pkg; } && python3 -m ziglang build --cache-dir ../../.zig-cache -Drelease --prefix zig-out/release > /tmp/b.log 2>&1 || { tail -40 /tmp/b.log; exit 1; }; python3 accuracy.py'
bash /home/claude/work/build/remote.sh start mesh-limit accuracy \
 "$B tran_chain_1k op_chain_10k op_mesh_1k_shuffled" "$B logic_1k" "$B sram_1k" "$B mesh_600" "$B tran_post_2k" \
 "$B ring_10k" "$B logic_10k" "$B sram_10k" "$B sampler_10k" "$B tran_chain_10k"
