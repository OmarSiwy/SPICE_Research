#!/usr/bin/env python3
"""The paid run of the card's window, one command, started by the lead with the owner present:

    modal run --detach research/campaign/card/core/paid/run.py

Makes the image (compiles everything, no card), then takes one H100 with 16 cores once. One log, whole after every part, its verdict at its end:
    modal volume get cc-card window results && python3 judge.py results/H100.txt

    python3 run.py --dry <folder of run.sh image> <log>      the same parts by the same loop here, no Modal
"""
import os, subprocess, sys, time

# (name, seconds it may take), in the order of what they decide. A part may start until 30 s before the cap.
PARTS = [("pll", 60), ("clocking", 75), ("cpu", 150), ("logic", 45), ("sram", 45), ("graph", 30), ("kernels", 45), ("tune", 60)]
BRANCH, OUT, HERE = "run/card-window", "/opt/window", "research/campaign/card/core/paid"
CAP = 420


def session(folder, out, log, keep=lambda: None):
    """Runs the parts one by one, each inside its limit; returns how many went through."""
    began, good = time.monotonic(), 0
    os.makedirs(os.path.dirname(os.path.abspath(log)), exist_ok=True)
    asked = "nvidia-smi --query-gpu=name,driver_version,clocks.max.sm,memory.total --format=csv,noheader; grep -m1 'model name' /proc/cpuinfo; nproc"
    with open(log, "w") as file:
        def say(text): file.write(text); file.flush(); print(text, end="", flush=True)
        say(subprocess.run(asked, shell=True, capture_output=True, text=True).stdout)
        for name, limit in PARTS:
            left = CAP - 30 - (time.monotonic() - began)
            if left < 10: say(f"### {name}: not started, {left:.0f} s left\n"); continue
            say(f"### {name}\n"); start = time.monotonic()
            part = subprocess.Popen(["bash", os.path.join(folder, "run.sh"), "part", out, name], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                text, code = part.communicate(timeout=min(limit, left))[0], part.returncode
            except subprocess.TimeoutExpired:
                os.killpg(part.pid, 9); text, code = part.communicate()[0], "over its time"
            good += code == 0
            say(text.decode() + f"### {name}: exit {code}, {time.monotonic() - start:.1f} s\n"); keep()
        file.flush()
        say(subprocess.run([sys.executable, os.path.join(folder, "judge.py"), log], capture_output=True, text=True).stdout)
    keep()
    return good


if __name__ == "__main__" and "--dry" in sys.argv:
    at = sys.argv.index("--dry")
    print(session(os.path.dirname(os.path.abspath(__file__)), sys.argv[at + 1], sys.argv[at + 2]), "of", len(PARTS), "parts went through"); sys.exit()

import modal  # noqa: E402

app = modal.App("cc-card-window")
volume = modal.Volume.from_name("cc-card", create_if_missing=True)
RECIPE = [f"git clone -q --depth 1 -b {BRANCH} https://github.com/OmarSiwy/SPICE_Research.git /w && git -C /w log --oneline -1",
          'export NV=$(python3 -c "import nvidia, os; print(os.path.join(list(nvidia.__path__)[0], \'cu13\'))") && (chmod +x $NV/bin/* $NV/nvvm/bin/* || true) && '
          f"bash /w/{HERE}/run.sh image {OUT}"]
APT, PIP = ["git", "g++", "xz-utils"], ["ziglang==0.17.1", "nvidia-cuda-nvcc==13.0.88", "nvidia-cuda-crt==13.0.88", "nvidia-cuda-runtime==13.0.96", "nvidia-nvvm==13.0.88"]


def build():
    """The image's last step; a function, since only those take cores (modal 1.6.2)."""
    subprocess.run(["bash", "-c", " && ".join(RECIPE)], check=True)


image = modal.Image.debian_slim(python_version="3.12").apt_install(*APT).pip_install(*PIP).run_function(build, cpu=16, memory=32768, timeout=1200)


@app.function(image=image, gpu="H100", volumes={"/vol": volume}, cpu=(16, 16), memory=32768, timeout=CAP, retries=0, max_containers=1, single_use_containers=True, scaledown_window=2)
def h100():
    try:
        session(f"/w/{HERE}", OUT, "/vol/window/H100.txt", volume.commit)
    finally:
        volume.commit()


@app.local_entrypoint()
def main():
    print("started", h100.spawn().object_id)
