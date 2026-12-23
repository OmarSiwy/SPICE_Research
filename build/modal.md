# CLOSED (22 Dec, 13:12)

The owner: "Modal will run out in $1 spend, so until I get more spend, just do things yourself". **Start nothing on Modal**, not even a small run, until this line is gone. No way round the workspace's limit, and no other cloud.

Until then: counts and builds on GitHub's machines (`remote.sh`, `ci.sh`), timings here through `timed.sh`, one core. A ratio of two programs interleaved in ONE GitHub job, repeated in three jobs, may be quoted as "indicative, shared machine", never as a time. What needs 16 cores or a card: write it so that it is ready, and put it in `/home/claude/work/build/modal-wanted.tsv` (batch, what, container, minutes, dollars, what it decides), most decisive first.

---

# Running on Modal (22 Dec, 12:30)

The owner, 12:27: "Yeah we have money in modal. Go crazy". So real cores and cards are open to every agent, without asking for each run. This replaces "no Modal, no card, no cloud" and the one-container rule.

**What to put there.** Anything timed (alone in its container, no queue here), anything on 16 or 32 real cores, cards (H100, A100), long counting runs, builds. Edits and quick checks stay here.

**How.** Load `mcp__Modal__modal_exec_python` with ToolSearch; environment `Claude`. A call lives 90 s at most, so start detached and poll. Containers clone the public repositories, so push your branch first (`build/ci.sh start <branch>` or `remote.sh`); nothing is pasted.

```python
import modal
app = modal.App("cc-<batch>-<what>")
image = modal.Image.debian_slim(python_version="3.12").apt_install("git","g++","make","util-linux","procps","curl","libgomp1").pip_install("ziglang==0.17.1")
CMD = """set -e
git clone -q --depth 1 -b <branch> https://github.com/OmarSiwy/SPICE_Research.git /w; cd /w; git log --oneline -1; lscpu
<your commands; end with the results on stdout>"""
if __name__ == "__main__":
    with app.run(detach=True):
        sb = modal.Sandbox.create("bash","-c",CMD, app=app, image=image, cpu=(16,16), memory=32768, timeout=1200, runtime="vm")
        print(sb.object_id, app.app_id)
```
Later call: `sb = modal.Sandbox.from_id("sb-..."); print(sb.poll()); print(sb.stdout.read())` once it has ended. A card: `gpu="H100"` or `gpu="A100-80GB"` and no `runtime="vm"` unless it works there. ngspice, VerA and the testbed's data: `research/testbed/remote/setup.sh` makes them from public sources; keep them in a volume of your own (`cc-<batch>`) so that they are made once.

**Rules**
- `runtime="vm"` for anything timed on a CPU: threads then sit on real cores. Print `lscpu`; repeat on a second container before you quote a number, since hosts differ (Intel and AMD) and neighbours are noisy. Interleave the two sides of a comparison in ONE container.
- Always a `timeout` (at most 3,600 s) and nothing left running: no deployments, schedules, retries or warm containers. Stop your own apps when done (`modal app stop <ap-...>`), nobody else's; never touch the volume `r4gpu-data` or the two `modal-mcp-*` apps.
- At most 4 containers of yours at once; at most 2 with a card.
- One line for each run in `/home/claude/work/build/modal-spend.tsv` when it ends: time, batch, container (cores or card), seconds, what for, result in five words. Estimate the cost: a core about $0.00004/s, 1 GB about $0.000007/s, an H100 $0.0012/s, an A100 80 GB $0.00075/s. I look at the sum; past $25 for one batch, ask me first.
- No secrets, no owner's files, nothing that is not already public.

- `hotpath` counts page faults and does not carry over to Modal: 21 to 29 checks fail there on any commit. Run it on the home machine only.
