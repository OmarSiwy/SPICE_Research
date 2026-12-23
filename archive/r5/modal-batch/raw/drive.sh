#!/bin/bash
# r5 batch driver: host, checks, all.sh (pass 1), additions, more passes while under $1 seconds.
S=$SECONDS; L=$1; O=/vol/r5/out-$2; mkdir -p $O /w/b; cd /w; date -u +%FT%TZ > $O/host.txt
{ lscpu; lscpu -e; uptime; cat /sys/fs/cgroup/cpu.max; gcc --version | head -1; } >> $O/host.txt 2>&1; sync /vol
grep -q avx512f /proc/cpuinfo || { echo "NO AVX512" | tee -a $O/host.txt; sync /vol; exit 3; }
cat /vol/r5/p[01][0-9][0-9] | base64 -d > b.tar.xz
echo "c44d57816dfa6855679cc5168f874e558c586b4dda789388971645756ddb582e  b.tar.xz" | sha256sum -c - >> $O/host.txt || exit 4
tar xJf b.tar.xz -C b; A=$(dirname $(find b -name all.sh)); cp /vol/r5/topo.c .; gcc -O2 -march=native -pthread topo.c -o topo
timeout 60 ./topo > $O/topo.txt 2>&1; sync /vol
p=0; d=0; while [ $((SECONDS-S+d+d/8)) -lt $L ]; do p=$((p+1)); t=$SECONDS; bash $A/all.sh > $O/pass$p.txt 2>&1; d=$((SECONDS-t)); echo "pass $p: $d s, load $(cut -d' ' -f1-3 /proc/loadavg)" >> $O/host.txt
[ $p = 1 ] && { cd $A; for c in 16; do echo "### lines 0 $c"; ./runtime_bench lines 0 $c; done; for c in 2 8 16; do echo "### pipe 0 $c"; ./pipe 100 10 6000 20 0 $c; ./pipe 50 0 8000 20 0 $c; done; cd /w; } > $O/extra.txt 2>&1; sync /vol; done
cp $O/pass1.txt /vol/r5-batch.txt; echo "finished $((SECONDS-S)) s" >> $O/host.txt; sync /vol; echo finished
