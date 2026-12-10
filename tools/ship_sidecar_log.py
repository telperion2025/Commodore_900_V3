#!/usr/bin/env python3
"""Sidecar log shipper: run from wumpdisk-log.yml after any wumpdisk run
completes. Downloads the completed run's job list and log archive through
the GitHub REST API (GITHUB_TOKEN can read its own repo's run logs, which
the dev sandbox cannot) and commits them to the ci-log-<run> branch.
"""
import base64, io, json, os, sys, urllib.request, urllib.error, zipfile

repo = os.environ["REPO"]
run = os.environ["RUNID"]
tok = os.environ["GH_TOKEN"]
api = f"https://api.github.com/repos/{repo}"

def call(req, raw=False):
    req.add_header("Authorization", f"Bearer {tok}")
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("User-Agent", "c900-log-ship")
    try:
        with urllib.request.urlopen(req) as r:
            b = r.read()
            return b if raw else json.loads(b or b"{}")
    except urllib.error.HTTPError as e:
        print("HTTP", e.code, e.read().decode()[:300])
        sys.exit(1)

branch = f"ci-log-{run}"
head = call(urllib.request.Request(f"{api}/git/ref/heads/main"))["object"]["sha"]
try:
    call(urllib.request.Request(f"{api}/git/refs", data=json.dumps(
        {"ref": f"refs/heads/{branch}", "sha": head}).encode(), method="POST"))
except SystemExit:
    sys.exit(1)

files = {}
jobs = call(urllib.request.Request(f"{api}/actions/runs/{run}/jobs"))
summary = [f"{j['name']}: {j['status']}/{j['conclusion']} "
           + "; ".join(f"{s['name']}={s['conclusion']}" for s in j.get("steps", []))
           for j in jobs.get("jobs", [])]
files[f"ci-logs/wumpdisk-run-{run}-jobs.txt"] = "\n".join(summary).encode()
for j in jobs.get("jobs", []):
    for s in j.get("steps", []):
        for a in ([x for x in s.get("annotations", []) if isinstance(x, dict)] if isinstance(s.get("annotations"), list) else []):
            summary.append(f"ANNOTATION {j['name']}/{s['name']}: {a.get('message')}")
files[f"ci-logs/wumpdisk-run-{run}-jobs.txt"] = "\n".join(summary).encode()

try:
    zbytes = call(urllib.request.Request(f"{api}/actions/runs/{run}/logs"), raw=True)
    zf = zipfile.ZipFile(io.BytesIO(zbytes))
    for name in zf.namelist():
        base = os.path.basename(name)
        if base:
            files[f"ci-logs/steplogs/{run}/{base}"] = zf.read(name)
except SystemExit:
    sys.exit(1)
except Exception as e:
    files[f"ci-logs/steplogs/{run}/ERROR.txt"] = f"zip download failed: {e}".encode()

tree_items = []
for path, data in files.items():
    blob = call(urllib.request.Request(f"{api}/git/blobs", data=json.dumps(
        {"content": base64.b64encode(data).decode(), "encoding": "base64"}).encode(),
        method="POST"))
    tree_items.append({"path": path, "mode": "100644", "type": "blob", "sha": blob["sha"]})
tree = call(urllib.request.Request(f"{api}/git/trees", data=json.dumps(
    {"base_tree": head, "tree": tree_items}).encode(), method="POST"))
commit = call(urllib.request.Request(f"{api}/git/commits", data=json.dumps(
    {"message": f"ci-logs: wumpdisk run {run} (sidecar: jobs + step logs)",
     "tree": tree["sha"], "parents": [head]}).encode(), method="POST"))
call(urllib.request.Request(f"{api}/git/refs/heads/{branch}",
    data=json.dumps({"sha": commit["sha"], "force": True}).encode(), method="PATCH"))
print("sidecar shipped", len(files), "files to", branch)
