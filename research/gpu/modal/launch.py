"""The two launches of a card session, as run inline through the Modal tool
(each body below is pasted into one `modal_exec_python` call, with its
arguments filled in): the CPU build sandbox, and the GPU function of one
card. Both are ephemeral apps run detached; results are files on the volume
`gpu6-core`, read back with `read` below.

Limits kept here (research/gpu/SPEND.md): the build sandbox has 16 cores and
a 2,400 s timeout; a GPU function has a timeout of at most 600 s, no retries,
one container, single use, a scale-down window of 2 s and no access to Modal
from inside (`restrict_modal_access=True`).
"""

import modal

VOLUME = "gpu6-core"


def build(tag, sha256, patches):
    """Starts the build sandbox; returns its id for `modal-poll`."""
    app = modal.App("gpu6-build")
    image = (
        modal.Image.debian_slim(python_version="3.12")
        .apt_install("xz-utils", "patch")
        .pip_install("ziglang==0.17.1")
    )
    volume = modal.Volume.from_name(VOLUME)
    with app.run(detach=True):
        sandbox = modal.Sandbox.create(
            "bash", "/vol/scripts/build.sh", tag, sha256, *patches,
            app=app, image=image, cpu=16, memory=32768, timeout=2400,
            volumes={"/vol": volume},
        )
    return sandbox.object_id


def card(gpu, bin_tag, run_tag, commit, timeout, modes="fast"):
    """Starts one card's session; returns the call id for `modal-poll`.
    One at a time: start a card only after the previous card's app has
    stopped (`modal app list`), per the brief."""
    assert gpu in ("L4", "A100", "A100-80GB", "H100")
    assert timeout <= 600
    app = modal.App(f"gpu6-{gpu.lower()}")
    volume = modal.Volume.from_name(VOLUME)

    @app.function(
        gpu=gpu, cpu=8, memory=32768, timeout=timeout, volumes={"/vol": volume},
        restrict_modal_access=True, retries=0, max_containers=1,
        single_use_containers=True, scaledown_window=2,
        image=modal.Image.debian_slim(python_version="3.12"), serialized=True,
    )
    def session():
        import subprocess
        subprocess.run(["bash", "/vol/scripts/card.sh", bin_tag, run_tag, commit, "calibrate", modes], check=False)

    with app.run(detach=True):
        call = session.spawn()
    return call.object_id


def read(path):
    """The text of a file on the volume."""
    volume = modal.Volume.from_name(VOLUME)
    return b"".join(volume.read_file(path)).decode()
