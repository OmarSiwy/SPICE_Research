#!/bin/bash
# Rehearses the first card run on a machine without a card and without Modal's service (a GitHub runner with docker).
#   check.sh image       the launch script read by the real `modal` package with the network closed; its image recipe, word for word, in
#                        docker; then inside it: the programs on a processor, the whole session where every part fails for want
#                        of a card, and the session with processor builds in the programs' places, judged
#   check.sh hip         the same sources through hipcc for two AMD cards
#   check.sh loop <...>  ../kernel/check_loop.sh: loop.cu on a processor against the testbed
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
case $1 in
image)
  python3 -m venv /tmp/v && /tmp/v/bin/pip install -q modal; cd /tmp; rm -rf recipe; mkdir recipe
  /tmp/v/bin/python - "$here" <<'P'
import json, socket, sys
def closed(*a, **k): raise SystemExit("the script tried to reach the network")
socket.socket.connect = closed; socket.create_connection = closed; socket.getaddrinfo = closed
sys.path.insert(0, sys.argv[1]); import modal, first_run as f
print("modal", modal.__version__, "| functions", sorted(f.app.registered_functions), "| cap", f.CAP, "s, parts", sum(s for _, s in f.PARTS), "s")
run = lambda text: "RUN " + json.dumps(["bash", "-c", text]) + "\n"
open("/tmp/recipe/Dockerfile", "w").write("FROM python:3.12-slim-bookworm\n" + run("apt-get update -q && apt-get install -y -q " + " ".join(f.APT)) + run("pip install -q " + " ".join(f.PIP)) + "".join(map(run, f.RECIPE)))
P
  cat recipe/Dockerfile; docker build -q -t first recipe; docker history first --format '{{.Size}} {{.CreatedBy}}' | cut -c1-120 | head -6
  docker run --rm -v "$PWD/recipe:/out" first bash -c 'set -eo pipefail; cd /w/research/campaign/card/first && ls -la /opt/first && bash first.sh host /tmp/h /opt/first && cp -r /opt/first /tmp/copy
    echo "=== no card"; python3 first_run.py --dry /opt/first /out/none.txt | tail -60; python3 judge.py /out/none.txt || true
    echo "=== processor builds in the place of four programs"; for p in barrier layout solve sweep; do cp /tmp/h/$p.host /tmp/copy/$p; done
    printf "#!/bin/bash\necho H100 stand-in\n" > /usr/local/bin/nvidia-smi; chmod +x /usr/local/bin/nvidia-smi
    python3 first_run.py --dry /tmp/copy /out/processor.txt; echo "=== judged (its times mean nothing)"; python3 judge.py /out/processor.txt | tee /out/judged.txt || true'
  # What does not depend on a clock must hold there: the meeting's bits, both layouts' and the window of logic's counts and residuals.
  for want in "PASS: barrier" "PASS: pll: applications" "PASS: clocking: applications"; do grep -q "$want" recipe/judged.txt || { echo "MISSING: $want"; exit 1; }; done
  grep -q "solve: 9 applications" recipe/processor.txt || { echo "MISSING: the solve of logic"; exit 1; }; echo "REHEARSED" ;;
hip)
  docker run --rm -v "$here/../../../..:/r:ro" ubuntu:24.04 bash -c 'set -e; export DEBIAN_FRONTEND=noninteractive; apt-get update -q >/dev/null; apt-get install -y -q hipcc libamdhip64-dev rocm-device-libs-17 g++ > /tmp/log 2>&1 || { tail -5 /tmp/log; exit 1; }
    hipcc --version | head -2; cd /r/research/campaign/card/first
    for card in gfx90a gfx942; do for p in barrier.cu layout.cu ../kernel/solve.cu ../../paths/kernel/sweep.cu ../kernel/loop.cu; do
      if hipcc -x hip --offload-arch=$card -O2 -std=c++17 -I hip -include hip/as_cuda.h -c $p -o /tmp/o.o > /tmp/log 2>&1; then echo "HIP $card $p: compiles, $(stat -c %s /tmp/o.o) bytes"; else echo "HIP $card $p: FAILS"; grep -m6 error /tmp/log || tail -4 /tmp/log; fi; done; done' ;;
loop) shift; KINDS=0 bash "$here/../kernel/check_loop.sh" "$@" ;;
*) sed -n '2,8p' "$0"; exit 2 ;;
esac
