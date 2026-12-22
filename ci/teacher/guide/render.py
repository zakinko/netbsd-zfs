#!/usr/bin/env python3
"""Put what run.py recorded into the guide: each block that ran becomes
a console block, its lines prompted, each followed by its output.

    render.py GUIDE.md OUT.md RUN.json...
"""
import json
import re
import sys

PROMPT = {"server": "netbsd# ", "tgz": "netbsd# ", "client": "client# "}

src, dst = sys.argv[1], sys.argv[2]
res = {}
for f in sys.argv[3:]:
    res.update(json.load(open(f)))
lines = open(src).read().split("\n")
out = []
i = n = 0
missing = []
while i < len(lines):
    m = re.match(r"<!-- run: (\S+) -->$", lines[i])
    if m and i + 1 < len(lines) and lines[i + 1].startswith("```sh"):
        j = i + 2
        while not lines[j].startswith("```"):
            j += 1
        rec = res.get(str(n))
        if m.group(1).startswith("build"):
            # The build's output is long and says nothing to the reader;
            # the commands stay as they are.
            if rec is None:
                missing.append(n)
            out.extend(lines[i + 1:j + 1])
        elif rec is None:
            missing.append(n)
            out.extend(lines[i + 1:j + 1])
        else:
            out.append("```console")
            for line, o, rc, sec in rec:
                if not line.strip():
                    out.append("")
                    continue
                if line.lstrip().startswith("#"):
                    out.append(line)
                    continue
                out.append(PROMPT[m.group(1)] + line)
                if o:
                    out.extend(o.rstrip("\n").split("\n"))
            out.append("```")
        n += 1
        i = j + 1
        continue
    out.append(lines[i])
    i += 1
open(dst, "w").write("\n".join(out))
if missing:
    print("not run:", missing, file=sys.stderr)
    sys.exit(1)
