#!/usr/bin/env python3
"""等 GitHub Actions 最新一次构建，成功就下载 APK 到本地。

用法：GITHUB_TOKEN=xxx python3 tools/watch_build.py [sha前缀] [输出路径]
不设 GITHUB_TOKEN 时读 ~/.dsh/secrets/github.token（本机开发用）。
"""
import io
import os
import re
import sys
import time
import zipfile
from pathlib import Path

import requests

REPO = os.environ.get("XI_REPO", "kuozjk/xi-chat")
sha = sys.argv[1] if len(sys.argv) > 1 else None
out = sys.argv[2] if len(sys.argv) > 2 else "/sdcard/Download/DSH-Go/xi-chat-tech-verify.apk"
token = os.environ.get("GITHUB_TOKEN", "")
if not token:
    token = Path.home().joinpath(".dsh/secrets/github.token").read_text().strip()
H = {"Authorization": "Bearer " + token, "Accept": "application/vnd.github+json"}
base = "https://api.github.com/repos/" + REPO

run = None
for _ in range(20):
    rs = requests.get(base + "/actions/runs?per_page=5", headers=H, timeout=20).json().get("workflow_runs", [])
    for r in rs:
        if sha is None or r["head_sha"].startswith(sha):
            run = r["id"]
            break
    if run:
        break
    time.sleep(3)
print("run", run, flush=True)
if not run:
    sys.exit(1)
for _ in range(60):
    j = requests.get(f"{base}/actions/runs/{run}", headers=H, timeout=20).json()
    if j.get("status") == "completed":
        print("completed", j.get("conclusion"), flush=True)
        break
    time.sleep(10)
if j.get("conclusion") != "success":
    logs = requests.get(f"{base}/actions/runs/{run}/logs", headers=H, timeout=60)
    z = zipfile.ZipFile(io.BytesIO(logs.content))
    t = b"".join(z.read(n) for n in z.namelist()).decode("utf-8", "ignore")
    for l in t.splitlines():
        if re.search(r"error|Error|FAILED|\.kt:|\.dart:", l):
            print(l[:400])
    sys.exit(2)
arts = requests.get(f"{base}/actions/runs/{run}/artifacts", headers=H, timeout=20).json()
_arts = arts.get("artifacts", [])
_dbg = [a for a in _arts if "debug" in a.get("name", "")]
for a in (_dbg or _arts):
    r = requests.get(a["archive_download_url"], headers=H, timeout=120)
    z = zipfile.ZipFile(io.BytesIO(r.content))
    for n in z.namelist():
        if n.endswith(".apk"):
            data = z.read(n)
            Path(out).write_bytes(data)
            print("APK", out, len(data))
