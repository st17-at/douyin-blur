#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
gh_build.py —— 通过 GitHub REST API 建仓库 + 推代码 + 跑 Actions + 取回 deb。

只依赖 Python 标准库。适合 github.com 网页打不开、但 api.github.com 能通的网络。

用法:
  GH_TOKEN=ghp_xxx python3 tools/gh_build.py --repo douyin-blur
  GH_TOKEN=ghp_xxx python3 tools/gh_build.py --repo douyin-blur --logs

需要 token 权限（fine-grained）:
  Administration: Read and write   （建仓库）
  Contents:       Read and write   （推文件）
  Workflows:      Read and write   （推 .github/workflows/build.yml）
  Metadata:       Read-only        （默认自带）

classic token 就勾 repo + workflow 两个 scope。
"""

import argparse
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
import io

API = "https://api.github.com"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SKIP_DIRS = {".git", "dist", "packages", ".theos", "__pycache__"}
SKIP_EXT = {".deb", ".dylib", ".pyc"}


def log(msg):
    print(msg, flush=True)


class _SafeRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is not None:
            old_host = urllib.parse.urlsplit(req.full_url).netloc
            new_host = urllib.parse.urlsplit(newurl).netloc
            if new_host != old_host:
                try:
                    new.remove_header("Authorization")
                except Exception:  # noqa: BLE001
                    pass
                new.unredirected_hdrs.pop("Authorization", None)
                new.headers.pop("Authorization", None)
        return new


class GH:
    def __init__(self, token):
        self.token = token
        self.opener = urllib.request.build_opener(_SafeRedirect)

    def req(self, method, path, data=None, raw=False, attempts=4):
        """带重试的请求：这条网络链路会 IncompleteRead / 超时，必须自己扛。"""
        url = path if path.startswith("http") else API + path
        body = None
        headers = {
            "Authorization": "Bearer " + self.token,
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "dsh-gh-build",
            "Connection": "close",
        }
        if data is not None:
            body = json.dumps(data).encode()
            headers["Content-Type"] = "application/json"

        last = None
        for attempt in range(1, attempts + 1):
            request = urllib.request.Request(url, data=body, headers=headers, method=method)
            try:
                with self.opener.open(request, timeout=120) as resp:
                    payload = resp.read()
                if raw:
                    return payload
                if not payload:
                    return {}
                return json.loads(payload.decode())
            except urllib.error.HTTPError as exc:
                detail = exc.read().decode(errors="replace")[:500]
                # 4xx 是确定性错误，重试没意义
                if exc.code < 500:
                    raise RuntimeError("%s %s -> %s: %s" % (method, url, exc.code, detail))
                last = RuntimeError("%s %s -> %s: %s" % (method, url, exc.code, detail))
            except Exception as exc:  # noqa: BLE001  网络层截断 / 超时
                last = exc
            if attempt < attempts:
                wait = 2 * attempt
                log("    网络抖动(%s)，%ds 后重试 %d/%d" %
                    (type(last).__name__, wait, attempt, attempts - 1))
                time.sleep(wait)
        raise last

    # ---------------------------------------------------------------- 基础

    def me(self):
        return self.req("GET", "/user")

    def ensure_repo(self, owner, name, private=True):
        try:
            return self.req("GET", "/repos/%s/%s" % (owner, name))
        except RuntimeError as exc:
            if " 404" not in str(exc):
                raise
        log("==> 建仓库 %s/%s (private=%s)" % (owner, name, private))
        try:
            return self.req("POST", "/user/repos", {
                "name": name,
                "private": private,
                "description": "DouyinBlur —— 抖音后台模糊 tweak",
                "auto_init": False,
            })
        except RuntimeError:
            # 建仓请求可能已经成功、只是响应被截断
            return self.req("GET", "/repos/%s/%s" % (owner, name))

    # ---------------------------------------------------------------- 一次性推全部文件

    def collect_files(self):
        files = []
        for dirpath, dirnames, filenames in os.walk(ROOT):
            dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
            for fn in filenames:
                if os.path.splitext(fn)[1] in SKIP_EXT:
                    continue
                if fn == ".keep":
                    continue
                full = os.path.join(dirpath, fn)
                rel = os.path.relpath(full, ROOT).replace(os.sep, "/")
                with open(full, "rb") as fh:
                    files.append((rel, fh.read()))
        return sorted(files)

    def seed_repo(self, owner, name, branch):
        """空仓库不能直接建 blob（API 返回 409 Git Repository is empty），先塞一个文件起头。"""
        try:
            self.req("GET", "/repos/%s/%s/contents/README.md" % (owner, name))
            log("==> 仓库已有内容，跳过 seed")
            return
        except RuntimeError:
            pass
        log("==> 初始化仓库（seed README）")
        try:
            self.req("PUT", "/repos/%s/%s/contents/README.md" % (owner, name), {
                "message": "init",
                "branch": branch,
                "content": base64.b64encode(b"# init\n").decode(),
            })
        except RuntimeError as exc:
            if " 422" in str(exc) or " 409" in str(exc):
                log("    seed 被拒（可能已有内容），继续: %s" % exc)
            else:
                raise

    def push_tree(self, owner, name, files, message, branch="main"):
        log("==> 上传 %d 个文件（blob → tree → commit → ref）" % len(files))

        blobs = []
        for rel, data in files:
            res = self.req("POST", "/repos/%s/%s/git/blobs" % (owner, name), {
                "content": base64.b64encode(data).decode(),
                "encoding": "base64",
            })
            blobs.append({"path": rel, "mode": "100644", "type": "blob", "sha": res["sha"]})
            log("    · %s" % rel)

        tree = self.req("POST", "/repos/%s/%s/git/trees" % (owner, name),
                        {"tree": blobs})

        # 已有分支就带父提交，没有就是首个提交
        parents = []
        try:
            ref = self.req("GET", "/repos/%s/%s/git/ref/heads/%s" % (owner, name, branch))
            parents = [ref["object"]["sha"]]
        except RuntimeError:
            pass

        commit = self.req("POST", "/repos/%s/%s/git/commits" % (owner, name), {
            "message": message,
            "tree": tree["sha"],
            "parents": parents,
        })

        if parents:
            self.req("PATCH", "/repos/%s/%s/git/refs/heads/%s" % (owner, name, branch),
                     {"sha": commit["sha"], "force": True})
        else:
            self.req("POST", "/repos/%s/%s/git/refs" % (owner, name),
                     {"ref": "refs/heads/" + branch, "sha": commit["sha"]})

        log("==> commit %s" % commit["sha"][:10])
        return commit["sha"]

    # ---------------------------------------------------------------- Actions

    def wait_run(self, owner, name, sha, timeout=900):
        log("==> 等待 Actions 跑起来…")
        deadline = time.time() + timeout
        run = None
        while time.time() < deadline:
            data = self.req("GET", "/repos/%s/%s/actions/runs?per_page=10" % (owner, name))
            for item in data.get("workflow_runs", []):
                if item.get("head_sha") == sha:
                    run = item
                    break
            if run and run.get("status") == "completed":
                break
            if run:
                log("    状态: %s" % run.get("status"))
            time.sleep(10)

        if not run:
            raise RuntimeError("没等到 workflow run（检查 .github/workflows/build.yml 是否推上去了）")

        log("==> run #%s 结束: %s / %s" % (run["run_number"], run["status"],
                                          run.get("conclusion")))
        return run

    def artifacts(self, owner, name, run_id, out_dir):
        data = self.req("GET", "/repos/%s/%s/actions/runs/%s/artifacts"
                        % (owner, name, run_id))
        items = data.get("artifacts", [])
        if not items:
            return []
        os.makedirs(out_dir, exist_ok=True)
        got = []
        for item in items:
            log("==> 下载 artifact: %s (%.1f KB)" % (item["name"], item["size_in_bytes"] / 1024))
            blob = self.req("GET", item["archive_download_url"], raw=True)
            with zipfile.ZipFile(io.BytesIO(blob)) as zf:
                for member in zf.namelist():
                    target = os.path.join(out_dir, os.path.basename(member))
                    with open(target, "wb") as fh:
                        fh.write(zf.read(member))
                    got.append(target)
                    log("    -> %s (%d 字节)" % (target, os.path.getsize(target)))
        return got

    def failed_logs(self, owner, name, run_id, tail=120):
        jobs = self.req("GET", "/repos/%s/%s/actions/runs/%s/jobs"
                        % (owner, name, run_id))
        for job in jobs.get("jobs", []):
            if job.get("conclusion") == "success":
                continue
            log("\n===== 失败 job: %s =====" % job.get("name"))
            try:
                raw = self.req("GET", "/repos/%s/%s/actions/jobs/%s/logs"
                               % (owner, name, job["id"]), raw=True)
                lines = raw.decode(errors="replace").splitlines()
                print("\n".join(lines[-tail:]))
            except Exception as exc:  # noqa: BLE001
                log("取日志失败: %s" % exc)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--token", default=os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN"))
    ap.add_argument("--repo", default="douyin-blur")
    ap.add_argument("--public", action="store_true", help="默认建私有仓库")
    ap.add_argument("--out", default="dist")
    ap.add_argument("--logs", action="store_true", help="失败时打印 job 日志尾部")
    ap.add_argument("--no-wait", action="store_true")
    ap.add_argument("--last-logs", action="store_true", help="不推送，直接看最近一次 run 的日志")
    ap.add_argument("--rerun", action="store_true", help="不推送，重跑最近一次 run")
    args = ap.parse_args()

    if not args.token:
        log("缺 token：export GH_TOKEN=... 或 --token")
        return 2

    gh = GH(args.token)
    me = gh.me()
    owner = me["login"]
    log("==> 已认证: %s" % owner)

    repo = gh.ensure_repo(owner, args.repo, private=not args.public)
    log("==> 仓库: %s" % repo["html_url"])

    if args.last_logs or args.rerun:
        data = gh.req("GET", "/repos/%s/%s/actions/runs?per_page=5" % (owner, args.repo))
        runs = data.get("workflow_runs", [])
        if not runs:
            log("还没有任何 run")
            return 1
        run = runs[0]
        log("==> 最近 run #%s: %s / %s" % (run["run_number"], run["status"], run.get("conclusion")))
        if args.rerun:
            gh.req("POST", "/repos/%s/%s/actions/runs/%s/rerun" % (owner, args.repo, run["id"]))
            log("已触发重跑")
            return 0
        gh.failed_logs(owner, args.repo, run["id"], tail=200)
        return 0

    branch = repo.get("default_branch") or "main"
    log("==> 默认分支: %s" % branch)

    gh.seed_repo(owner, args.repo, branch)

    files = gh.collect_files()
    sha = gh.push_tree(owner, args.repo, files,
                       "DouyinBlur: 抖音后台模糊 tweak（Logos-free / 可调强度 / 设置页内嵌开关）",
                       branch=branch)

    if args.no_wait:
        log("已推送，去 %s/actions 看进度" % repo["html_url"])
        return 0

    run = gh.wait_run(owner, args.repo, sha)
    out_dir = os.path.join(ROOT, args.out)

    if run.get("conclusion") == "success":
        got = gh.artifacts(owner, args.repo, run["id"], out_dir)
        log("\n==> 产物:")
        for path in got:
            log("    %s  %d 字节" % (path, os.path.getsize(path)))
        deb = [p for p in got if p.endswith(".deb")]
        if deb:
            log("\n装到设备: scp %s root@<手机IP>:/var/mobile/ && ssh root@<手机IP> 'dpkg -i %s'"
                % (deb[0], os.path.basename(deb[0])))
        return 0

    log("\n==> 构建失败，结论: %s" % run.get("conclusion"))
    if args.logs:
        gh.failed_logs(owner, args.repo, run["id"])
    else:
        log("加 --logs 看编译日志")
    return 1


if __name__ == "__main__":
    sys.exit(main())
