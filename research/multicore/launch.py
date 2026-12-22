"""The Modal side of the measurement. From a host that reaches Modal (the
`modal` package installed and its token set), one command measures a commit
end to end:

    python3 research/multicore/launch.py <commit> [run=<name>] [phases="..."] [cases="..."]

It packs the commit (`pack.sh`), puts the archive's chunks and this
directory's scripts on the volume `mc-multicore` (v2), builds the image from
`Dockerfile`, runs `remote.sh` in one sandbox, waits for it, stops the app,
copies the run's outputs back (`compact.py`'s files, under `runs/<name>/`) and
prints `report.py`'s tables. Every container it starts is logged to standard
error with its sandbox id and times, for the ledger (SPEND.md).

Where the shell cannot reach Modal (this builder's case), each function
below is pasted into one `modal_exec_python` call with its arguments filled
in, the chunks carried as text, and a large result saved to a file through
the tool rather than read (REPORT.md, "Rerun").

Limits kept here (the task brief): one container at a time; at most 32
physical cores (`cpu=(32, 32)`, request equal to limit); a timeout of at
most 2,400 s; no GPU; an ephemeral app run detached, nothing deployed. A
Sandbox does not retry, and has no access to Modal resources unless given
one ("a default Sandbox has no ability to ... access your Modal resources",
Modal's sandbox networking guide), which is what `restrict_modal_access=True`
asks of a Function. The VM runtime gives the measurement a Linux kernel of
its own (futexes and affinity as on a host) rather than gVisor's.
"""

import hashlib
import io
import json
import os
import subprocess
import sys
import tempfile
import time

import modal

VOLUME = "mc-multicore"
APP = "mc-multicore"
HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = ["remote.sh", "measure.py", "cores.py", "siblings.c", "pool_probe.zig", "models.sha256"]
# Every phase, with the drivers built on this host's calibrated machine file
# (REPORT.md: the archive's file is the 2-vCPU bench host's).
PHASES = "host prepare siblings pool calibrate machine measure"


def volume():
    return modal.Volume.from_name(VOLUME, create_if_missing=True, version=2)


def put(path, text, sha256_prefix):
    """Writes `text` to `path` on the volume after checking that it is the
    local file (the first 16 hex digits of its sha256, from pack.sh or
    `sha256sum`): a chunk copied wrong never reaches the volume."""
    data = text.encode()
    assert hashlib.sha256(data).hexdigest()[:16] == sha256_prefix, "differs from the local file"
    with volume().batch_upload(force=True) as batch:
        batch.put_file(io.BytesIO(data), path)
    return len(data)


def script(name, text, sha256_prefix):
    """One script of this directory, as `scripts/<name>`."""
    return put(f"/scripts/{name}", text, sha256_prefix)


def start(image_id, tag, run, sha256, commit, phases, cpu=32, timeout=2400, runtime="vm", env=None, archive=True):
    """Starts the measurement sandbox; returns its id for `modal-poll`. The
    bootstrap checks the archive's sha256, unpacks it into /work/core, copies
    the scripts into its research/multicore/ and hands over to remote.sh.
    `archive=False` (the probe phase) skips the archive."""
    assert cpu <= 32 and timeout <= 2400
    unpack = (f"cat /vol/src/{tag}/chunk-* | base64 -d >/work/core.tar.xz; "
              f"echo '{sha256}  /work/core.tar.xz' | sha256sum -c -; tar -xJf /work/core.tar.xz -C /work/core; ")
    boot = ("set -e; mkdir -p /work/core/research/multicore; " + (unpack if archive else "")
            + "cp /vol/scripts/* /work/core/research/multicore/; "
            + f"exec bash /work/core/research/multicore/remote.sh {tag} {run} {commit} {phases}")
    app = modal.App(APP)
    with app.run(detach=True):
        sandbox = modal.Sandbox.create(
            "bash", "-c", boot, app=app, image=modal.Image.from_id(image_id), cpu=(cpu, cpu),
            memory=65536, timeout=timeout, runtime=runtime, volumes={"/vol": volume()}, env=env or {},
        )
    return sandbox.object_id


def read(path):
    """The text of a file on the volume."""
    return b"".join(volume().read_file(path)).decode()


def fetch(run, into):
    """Copies out/<run>/ from the volume into the directory `into`."""
    prefix = f"out/{run}/"

    def walk(path):
        for entry in volume().listdir(path):
            if entry.type == modal.volume.FileEntryType.DIRECTORY:
                walk("/" + entry.path)
                continue
            target = os.path.join(into, entry.path[len(prefix):])
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, "wb") as handle:
                handle.write(b"".join(volume().read_file(entry.path)))

    walk("/" + prefix)


def stop_apps():
    """Stops every running app of this builder's name: a detached app stays
    up after its sandbox exits until it is stopped."""
    listed = subprocess.run(["modal", "app", "list", "--json"], capture_output=True, text=True, check=True)
    for app in json.loads(listed.stdout):
        if app["description"] == APP and app["stopped_at"] is None:
            subprocess.run(["modal", "app", "stop", "-y", app["app_id"]], check=True)
            print(f"stopped {app['app_id']}, created {app['created_at']}", file=sys.stderr)


def main():
    commit = sys.argv[1]
    options = dict(argument.split("=", 1) for argument in sys.argv[2:])
    tag = commit[:7]
    run = options.get("run", f"run-{tag}-{time.strftime('%Y%m%d%H%M%S', time.gmtime())}")
    with tempfile.TemporaryDirectory() as work:
        packed = subprocess.run(["bash", os.path.join(HERE, "pack.sh"), commit, work],
                                capture_output=True, text=True, check=True)
        sha256 = packed.stdout.split()[0]
        with volume().batch_upload(force=True) as batch:
            for index, name in enumerate(sorted(os.listdir(os.path.join(work, "chunks")))):
                batch.put_file(os.path.join(work, "chunks", name), f"/src/{tag}/chunk-{index:02d}")
            for name in SCRIPTS:
                batch.put_file(os.path.join(HERE, name), f"/scripts/{name}")
    image = modal.Image.from_dockerfile(os.path.join(HERE, "Dockerfile"))
    with modal.App(APP).run() as app:
        image.build(app)
    env = {"CASES": options["cases"]} if "cases" in options else None
    sandbox_id = start(image.object_id, tag, run, sha256, commit, options.get("phases", PHASES), env=env)
    print(f"started {sandbox_id} at {time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())}, run {run}", file=sys.stderr)
    sandbox = modal.Sandbox.from_id(sandbox_id)
    sandbox.wait(raise_on_termination=False)
    print(f"exited {sandbox.returncode} at {time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())}", file=sys.stderr)
    stop_apps()
    out = os.path.join(HERE, "runs", run)
    with tempfile.TemporaryDirectory() as raw:
        fetch(run, raw)
        subprocess.run([sys.executable, "-I", os.path.join(HERE, "compact.py"), raw, out], check=True)
    subprocess.run([sys.executable, "-I", os.path.join(HERE, "report.py"), out], check=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
