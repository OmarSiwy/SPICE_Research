#!/usr/bin/env python3
"""The first card run, one command:      modal run --detach research/campaign/card/first/first_run.py

Makes the image (compiles, unpacks; no card), then an H100, an A100, an H100, an A100, one after another, a new machine each time.
Results: volume cc-card, first/<card>-<1|2>.txt, written after every part. Read them with
    modal volume get cc-card first results && python3 research/campaign/card/first/judge.py results/*.txt
Cap: 300 s a card, four times: 2 x $0.44 + 2 x $0.31 = $1.50, and the image's few minutes of processor. Expected: about $0.50.

    python3 first_run.py --dry <folder of first.sh image or host> <report>      the same loop over the parts here, no Modal
"""
import os, subprocess, sys, time

# (name, seconds it may take); in the order of what they decide. Together under the 270 s in which a part may still start.
PARTS = [("barrier", 45), ("pll", 45), ("clocking", 45), ("solve", 25), ("sweep", 25), ("anchor", 30), ("loop", 50)]
BRANCH, OUT, SCRIPT = "run/card-first", "/opt/first", "/w/research/campaign/card/first/first.sh"
CAP = 300


def session(script, out, report, keep=lambda: None, room=CAP - 30):
    """Runs the parts one by one, each inside its limit; the report is whole after each. Returns how many went through."""
    began, good = time.monotonic(), 0
    os.makedirs(os.path.dirname(os.path.abspath(report)), exist_ok=True)
    card = subprocess.run("nvidia-smi --query-gpu=name,driver_version,clocks.max.sm,memory.total --format=csv,noheader", shell=True, capture_output=True, text=True)
    with open(report, "w") as file:
        def say(text): file.write(text); file.flush(); print(text, end="", flush=True)
        say((card.stdout.strip() or "no card here") + "\n")
        for name, limit in PARTS:
            left = room - (time.monotonic() - began)
            if left < 10: say(f"### {name}: not started, {left:.0f} s left\n"); continue
            say(f"### {name}\n"); start = time.monotonic()
            try:
                done = subprocess.run(["bash", script, "part", out, name], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=min(limit, left)); text, code = done.stdout, done.returncode
            except subprocess.TimeoutExpired as cut:
                text, code = (cut.stdout or b"").decode() if isinstance(cut.stdout, bytes) else (cut.stdout or ""), "over its time"
            good += code == 0
            say(text + f"### {name}: exit {code}, {time.monotonic() - start:.1f} s\n"); keep()
    return good


if __name__ == "__main__" and "--dry" in sys.argv:
    at = sys.argv.index("--dry"); print(session(os.path.join(os.path.dirname(os.path.abspath(__file__)), "first.sh"), sys.argv[at + 1], sys.argv[at + 2]), "parts went through"); sys.exit()

import modal  # noqa: E402

app = modal.App("cc-card-first")
volume = modal.Volume.from_name("cc-card", create_if_missing=True)
RECIPE = [f"git clone -q --depth 1 -b {BRANCH} https://github.com/OmarSiwy/SPICE_Research.git /w && git -C /w log --oneline -1",
          'export NV=$(python3 -c "import nvidia, os; print(os.path.join(list(nvidia.__path__)[0], \'cu13\'))") && (chmod +x $NV/bin/* $NV/nvvm/bin/* || true) && '
          f"bash {SCRIPT} image {OUT}"]
APT, PIP = ["git", "g++"], ["numpy==2.5.3", "nvidia-cuda-nvcc==13.0.88", "nvidia-cuda-crt==13.0.88", "nvidia-cuda-runtime==13.0.96", "nvidia-nvvm==13.0.88"]
image = modal.Image.debian_slim(python_version="3.12").apt_install(*APT).pip_install(*PIP).run_commands(*RECIPE)
SMALL = dict(image=image, volumes={"/vol": volume}, cpu=(4, 4), memory=16384, timeout=CAP, retries=0, max_containers=1, single_use_containers=True, scaledown_window=2)


def card(name, again, following):
    try:
        session(SCRIPT, OUT, f"/vol/first/{name}-{again}.txt", volume.commit)
    finally:
        volume.commit()
        if following:
            following[0].spawn(following[1])


@app.function(gpu="H100", **SMALL)
def h100(again):
    card("H100", again, (a100, again))


@app.function(gpu="A100-80GB", **SMALL)
def a100(again):
    card("A100", again, (h100, 2) if again == 1 else None)


@app.local_entrypoint()
def main():
    print("started", h100.spawn(1).object_id)
