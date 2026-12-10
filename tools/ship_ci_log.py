#!/usr/bin/env python3
"""Ship the CI run log to a ci-log-<run> branch via the GitHub REST API.

Replaces the old git-push route: when a step fails early (checkout, apt),
git-based shipping either never runs or fails silently, and the failure is
invisible from outside (the Actions log API is unreachable from the dev
sandbox). The API route works from the first step onward.
"""
import base64, os, sys, urllib.request, urllib.error, json

repo = os.environ["REPO"]
run = os.environ["RUNID"]
tok = os.environ.get("GH_TOKEN", "")
api = f"https://api.github.com/repos/{repo}"

def call(req):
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
    data = b"no ci-run.log produced (failure before first tee)"

branch = f"ci-log-{run}"
head = call(urllib.request.Request(f"{api}/git/ref/heads/main"))["object"]["sha"]
try:
    call(urllib.request.Request(f"{api}/git/refs", data=json.dumps(
        {"ref": f"refs/heads/{branch}", "sha": head}).encode(), method="POST"))
except SystemExit:
    # branch exists (re-run): keep going, we PATCH below
    pass
blob = call(urllib.request.Request(f"{api}/git/blobs", data=json.dumps(
    {"content": base64.b64encode(data).decode(), "encoding": "base64"}).encode(),
    method="POST"))
tree = call(urllib.request.Request(f"{api}/git/trees", data=json.dumps(
    {"base_tree": head,
     "tree": [{"path": f"ci-logs/wumpdisk-run-{run}.log", "mode": "100644",
               "type": "blob", "sha": blob["sha"]}]}).encode(), method="POST"))
commit = call(urllib.request.Request(f"{api}/git/commits", data=json.dumps(
    {"message": f"ci-logs: wumpdisk run {run} (API route)",
     "tree": tree["sha"], "parents": [head]}).encode(), method="POST"))
call(urllib.request.Request(f"{api}/git/refs/heads/{branch}",
    data=json.dumps({"sha": commit["sha"], "force": True}).encode(), method="PATCH"))
print("log shipped to", branch, len(data), "bytes")
