cd /home/claude/work/r5/small/kern
python3 -m ziglang build-lib --name latch -dynamic -OReleaseFast -fstrip -j1 -lc --dep contract --dep vera_abi --dep generated -Mroot=latch.zig \
  -Mcontract=/home/claude/work/vera-fork/lib/contract.zig -Mvera_abi=/home/claude/work/cc-vera/src/vera/abi.zig \
  --dep contract -Mgenerated=/home/claude/work/vera-gen/bsim4va.zig --cache-dir /home/claude/work/r5/small/zc -femit-bin=liblatch.so 2>&1
