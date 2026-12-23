"""REPLACED by ../first/first_run.py (23 Dec), which needs no build machine and carries these programs too. Not to be started.

Runs 2 and 3 on Modal with one command: `modal run --detach modal_cards.py`, or this file's text through the Modal tool.

A CPU container builds everything, then an H100 and an A100 run it, then each again on a second container. Results:
volume cc-card, runs/<card>-<1|2>.txt; `modal volume get cc-card runs`, then `judge.py runs/*.txt`.
Expected: 20 minutes, about $0.85. Never more than: 45 minutes of 8 cores and 32 GB ($1.47), two times 4 minutes of an H100
($0.35 each) and of an A100 ($0.25 each): $2.67.
"""
import modal

BRANCH = "run/card-cloud"
app = modal.App("cc-card-cloud")
volume = modal.Volume.from_name("cc-card", create_if_missing=True)
image = (modal.Image.debian_slim(python_version="3.12")
         .apt_install("git", "g++", "make", "sudo", "autoconf", "automake", "libtool", "bison", "flex", "xz-utils", "procps", "libgomp1", "file")
         .pip_install("nvidia-cuda-nvcc==13.0.88", "nvidia-cuda-crt==13.0.88", "nvidia-cuda-runtime==13.0.96", "nvidia-nvvm==13.0.88"))
START = f"""set -eo pipefail
export USER=root NV=$(python3 -c "import nvidia, os; print(os.path.join(list(nvidia.__path__)[0], 'cu13'))"); chmod +x $NV/bin/* $NV/nvvm/bin/* 2>/dev/null || true
git clone -q --depth 1 -b {BRANCH} https://github.com/OmarSiwy/SPICE_Research.git /w; cd /w; git log --oneline -1
"""
BUILD = START + """(while sleep 30; do echo "$(date +%T) $(free -m | awk '/Mem/{print $3}') MB $(ps -eo comm --sort=-pcpu | sed -n 2p)"; done) & trap "kill $!" EXIT
out=/vol/run3; mkdir -p $out /vol/runs; bash research/campaign/card/kernel/cards.sh link $out
[ -f $out/bsim4.ptx ] || { [ -f /vol/k1/bsim4.ptx ] && cp /vol/k1/bsim4.ptx $out/; } || true
cd research/testbed; bash remote/setup.sh machine 2>/dev/null; bash remote/setup.sh tools; make -s
python3 - <<'P'
import os, sys, tempfile
sys.path.insert(0, "."); import cases, compare
d = cases.describe("logic_10k"); d.watch = list(d.nodes); os.makedirs(cases.DATA + "/cases", exist_ok=True); base = cases.DATA + "/cases/logic_10k"
open(base + ".txt", "w").write(d.core_text())
with tempfile.TemporaryDirectory(dir=cases.DATA) as work:
    deck, files = cases.in_parts(d.ngspice_deck(work + "/out", fine=False), work + "/out", d.nodes); compare.run_ngspice(compare.NGSPICE, deck, work, "deck"); cases.write_table(base + ".ngspice", cases.read_parts(files))
P
bash ../campaign/card/kernel/cards.sh build $out"""
SMALL = dict(image=image, volumes={"/vol": volume}, retries=0, max_containers=1, single_use_containers=True, scaledown_window=2)


def shell(text, to):
    import subprocess
    done = subprocess.run(["bash", "-c", text], stdout=open(to, "w"), stderr=subprocess.STDOUT)
    volume.commit()
    return done.returncode


@app.function(cpu=(8, 8), memory=32768, timeout=2700, **SMALL)
def build():
    import os
    os.makedirs("/vol/runs", exist_ok=True)
    code = shell(BUILD, "/vol/runs/build.txt")
    if code:
        raise SystemExit(f"the build failed with {code}: runs/build.txt; no card was rented")
    h100.spawn(1)
    a100.spawn(1)


def card(name, again, following):
    volume.reload()
    shell(START.replace("set -eo pipefail", "set -o pipefail") + "bash research/campaign/card/kernel/cards.sh run /vol/run3", f"/vol/runs/{name}-{again}.txt")
    if again == 1:
        following.spawn(2)


@app.function(gpu="H100", cpu=(4, 4), memory=16384, timeout=240, **SMALL)
def h100(again):
    card("H100", again, h100)


@app.function(gpu="A100-80GB", cpu=(4, 4), memory=16384, timeout=240, **SMALL)
def a100(again):
    card("A100", again, a100)


@app.local_entrypoint()
def main():
    print(build.spawn().object_id)


if __name__ == "__main__":
    with app.run(detach=True):
        print(build.spawn().object_id, app.app_id)
