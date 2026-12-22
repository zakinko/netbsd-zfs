#!/usr/bin/env python3
"""Run the command blocks of the guide and record what they print.

A block to run is a ```sh fence preceded by a line <!-- run: WHERE -->.
WHERE is server (the NetBSD system, as root, over "ssh netbsd"), client
(this Linux host, as root), tgz (the NetBSD 11.0 system the tar.gz is
laid over, also "ssh netbsd"), build-netbsd (a NetBSD 11.0 system over
"ssh netbsd", no time limit) or build-linux (this host as this user, in
GUIDE_HOME or the home directory, no time limit).  Only the blocks whose WHERE is named on
the command line run, in the order of the file, one line at a time.
"shutdown -r now" waits for the system to come back.

    run.py GUIDE.md OUT.json WHERE...

OUT.json maps the block's number in the file to a list of
[line, output, exit status, seconds].
"""
import json
import os
import re
import subprocess
import sys
import time

PATH = "PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/pkg/sbin:/usr/pkg/bin; export PATH\n"


def blocks(text):
    out = []
    lines = text.split("\n")
    i = 0
    n = 0
    while i < len(lines):
        m = re.match(r"<!-- run: (\S+) -->$", lines[i])
        if m and i + 1 < len(lines) and lines[i + 1].startswith("```sh"):
            j = i + 2
            body = []
            while not lines[j].startswith("```"):
                body.append(lines[j])
                j += 1
            out.append((n, m.group(1), body))
            n += 1
            i = j
        i += 1
    return out


def boottime():
    r = subprocess.run(["ssh", "-o", "ConnectTimeout=5", "netbsd", "sh", "-s"],
                       input=PATH + "sysctl -n kern.boottime\n",
                       capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None


def run(where, line):
    if where == "build-linux":
        r = subprocess.run(["sh", "-c", line], capture_output=True, text=True,
                           stdin=subprocess.DEVNULL,
                           cwd=os.environ.get("GUIDE_HOME", os.path.expanduser("~")))
        return r.stdout + r.stderr, r.returncode
    if where == "client":
        r = subprocess.run(["sudo", "sh", "-c", line], capture_output=True,
                           text=True, stdin=subprocess.DEVNULL, timeout=900)
        return r.stdout + r.stderr, r.returncode
    if line.strip() == "shutdown -r now":
        old = boottime()
        subprocess.run(["ssh", "-o", "LogLevel=ERROR", "netbsd", "sh", "-s"],
                       input=PATH + "(sleep 2; shutdown -r now) >/dev/null 2>&1 &\n",
                       capture_output=True, text=True)
        for _ in range(90):
            time.sleep(5)
            new = boottime()
            if new and new != old:
                return "", 0
        return "did not come back\n", 1
    r = subprocess.run(["ssh", "-o", "LogLevel=ERROR", "netbsd", "sh", "-s"], input=PATH + line + "\n",
                       capture_output=True, text=True,
                       timeout=None if where.startswith("build") else 900)
    return r.stdout + r.stderr, r.returncode


def main():
    src, out, wheres = sys.argv[1], sys.argv[2], set(sys.argv[3:])
    res = {}
    tunnel = False
    for n, where, body in blocks(open(src).read()):
        if where not in wheres:
            continue
        if where == "client" and not tunnel:
            # The server's port 2049 is the VM's, forwarded here.
            subprocess.run(["ssh", "-f", "-N", "-o", "ExitOnForwardFailure=yes",
                            "-L", "2049:127.0.0.1:2049", "netbsd"], check=True)
            tunnel = True
        rec = []
        for line in body:
            if not line.strip() or line.lstrip().startswith("#"):
                rec.append([line, "", 0, 0])
                continue
            t = time.time()
            o, rc = run(where, line)
            if where.startswith("build"):
                o = "\n".join(o.split("\n")[-60:])
            rec.append([line, o, rc, round(time.time() - t)])
            print(f"[{where} {rc}] {line}\n{o}", flush=True)
        res[str(n)] = rec
        json.dump(res, open(out, "w"), indent=1)
    json.dump(res, open(out, "w"), indent=1)


main()
