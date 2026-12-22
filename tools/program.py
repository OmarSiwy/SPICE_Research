#!/usr/bin/env python3
"""Build release programs on a GitHub runner for another machine's processor (.github/workflows/program.yml).

program.py build     run the build that tools/program.json describes, for the processor in tools/program.cpu
program.py pack      print the asked files, stripped and packed, for program.py unpack
program.py unpack F  read such a log on stdin and write the files under the folder F
"""
import base64
import hashlib
import json
import lzma
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
HEAD, TAIL = "=== file ", "=== end of file"


def asked():
    return json.loads((ROOT / "tools/program.json").read_text())


def build():
    job = asked()
    cpu = (ROOT / "tools/program.cpu").read_text().strip()
    folder = ROOT / job["folder"]
    command = [sys.executable, "-m", "ziglang", "build", f"-Dcpu={cpu}", "--cache-dir", str(ROOT / ".zig-cache"), *job["args"]]
    print("in", job["folder"], *command[1:], flush=True)
    sys.exit(subprocess.run(command, cwd=folder, check=False).returncode)


def pack():
    job = asked()
    for name in job["files"]:
        path = ROOT / job["folder"] / name
        subprocess.run(["strip", str(path)], check=True)
        data = path.read_bytes()
        print(HEAD + json.dumps([name, hashlib.sha256(data).hexdigest()]))
        print(base64.encodebytes(lzma.compress(data)).decode(), end="")
        print(TAIL, flush=True)


def unpack(folder):
    name = digest = None
    lines, count = [], 0
    for line in sys.stdin:
        line = line.rstrip("\n")
        if line.startswith(HEAD):
            name, digest = json.loads(line[len(HEAD):])
            lines = []
        elif line == TAIL and name:
            data = lzma.decompress(base64.b64decode("".join(lines)))
            if hashlib.sha256(data).hexdigest() != digest:
                sys.exit(f"{name}: the digest does not match")
            path = (folder / name).resolve()
            if folder.resolve() not in path.parents:
                sys.exit(f"{name}: outside the folder")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            path.chmod(0o755)
            print(path, len(data), digest[:12])
            name, count = None, count + 1
        elif name:
            lines.append(line)
    if name or not count:
        sys.exit("no complete file in this log")


if __name__ == "__main__":
    match sys.argv[1:]:
        case ["build"]:
            build()
        case ["pack"]:
            pack()
        case ["unpack", where]:
            unpack(pathlib.Path(where))
        case _:
            sys.exit(__doc__)
