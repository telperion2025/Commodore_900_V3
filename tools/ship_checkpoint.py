#!/usr/bin/env python3
"""Ship ci-run.log so far to the ci-live-<run> branch (force-updated).

Called between pipeline stages so a wedged stage is OBSERVABLE in real
time: the ci-log-<run> branch only ever appears after the whole job ends,
so a hang anywhere (ROM fetch, dissect, emulator stage) was invisible and
burned the full 120-min job timeout before anyone could see where it
stuck. The API route is the same one as ship_ci_log.py (the Actions log
API is unreachable from the dev sandbox).
"""
import base64, os, sys, urllib.request, urllib.error, json

repo = os.environ["REPO"]
run = os.environ["RUNID"]
tok = os.environ.get("GH_TOKEN", "")
api = f"https://api.github.com/repos/{repo}"

def call(req, method=None):
    req.add_header("Authorization", f"Bearer {tok}")
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("User-Agent", "c900-log-ship")
    try:
        with urllib.request.urlopen(req) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        print("HTTP", e.code, e.read().decode()[:300])
        sys.exit(1)

if os.path.exists("ci-run.log"):
    data = open("ci-run.log", "rb").read()
else:
    data = b"no ci-run.log yet at this checkpoint"

branch = f"ci-live-{run}"
head = call(urllib.request.Request(f"{api}/git/ref/heads/main"))["object"]["sha"]
try:
    call(urllib.request.Request(f"{api}/git/refs", data=json.dumps(
        {"ref": f"refs/heads/{branch}", "sha": head}).encode(), method="POST"))
except SystemExit:
    pass  # branch exists from an earlier checkpoint: PATCH below updates it
blob = call(urllib.request.Request(f"{api}/git/blobs", data=json.dumps(
    {"content": base64.b64encode(data).decode(), "encoding": "base64"}).encode(),
    method="POST"))
tree = call(urllib.request.Request(f"{api}/git/trees", data=json.dumps(
    {"base_tree": head,
     "tree": [{"path": f"ci-logs/live-{run}.log", "mode": "100644",
               "type": "blob", "sha": blob["sha"]}]}).encode(), method="POST"))
commit = call(urllib.request.Request(f"{api}/git/commits", data=json.dumps(
    {"message": f"ci-live checkpoint: run {run} ({len(data)} bytes so far)",
     "tree": tree["sha"], "parents": [head]}).encode(), method="POST"))
call(urllib.request.Request(f"{api}/git/refs/heads/{branch}",
    data=json.dumps({"sha": commit["sha"], "force": True}).encode(), method="PATCH"))
print("live checkpoint shipped to", branch, len(data), "bytes")
