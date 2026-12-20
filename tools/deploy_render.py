#!/usr/bin/env python3
"""Orchestrate GitHub push and Render.com deployment for API and frontend."""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
RENDER_API_BASE = "https://api.render.com/v1"

DEFAULT_API_SERVICE_NAME = "rower-api-service"
DEFAULT_FRONTEND_SERVICE_NAME = "rower-dashboard-frontend"
DEFAULT_API_URL = "https://rower-api-service.onrender.com"
DEFAULT_BRANCH = "main"

TERMINAL_SUCCESS = {"live"}
TERMINAL_FAILURE = {
    "build_failed",
    "update_failed",
    "pre_deploy_failed",
    "canceled",
    "deactivated",
}


def load_dotenv(path: Path) -> None:
    if not path.exists():
        return
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = value


def log(msg: str, json_mode: bool) -> None:
    # Keep stdout clean for either JSON or the compact Telegram summary.
    print(msg, file=sys.stderr, flush=True)


def run_cmd(
    cmd: list[str],
    cwd: Path,
    timeout: int = 600,
    shell: bool = False,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=str(cwd),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
        shell=shell,
    )


def npm_cmd() -> str:
    return "npm.cmd" if os.name == "nt" else "npm"


def check_git(target_branch: str, allow_dirty: bool = False) -> dict[str, Any]:
    branch_res = run_cmd(["git", "rev-parse", "--abbrev-ref", "HEAD"], REPO_ROOT, timeout=30)
    if branch_res.returncode != 0:
        return {"ok": False, "error": branch_res.stderr.strip() or "Failed to detect git branch"}
    current_branch = branch_res.stdout.strip()

    status_res = run_cmd(["git", "status", "--porcelain"], REPO_ROOT, timeout=30)
    if status_res.returncode != 0:
        return {"ok": False, "error": status_res.stderr.strip() or "Failed to check git status"}
    dirty_files = [line for line in status_res.stdout.splitlines() if line.strip()]

    sha_res = run_cmd(["git", "rev-parse", "HEAD"], REPO_ROOT, timeout=30)
    commit_sha = sha_res.stdout.strip() if sha_res.returncode == 0 else ""

    subject_res = run_cmd(["git", "log", "-1", "--pretty=%s"], REPO_ROOT, timeout=30)
    commit_subject = subject_res.stdout.strip() if subject_res.returncode == 0 else ""

    remote_res = run_cmd(["git", "remote", "get-url", "origin"], REPO_ROOT, timeout=30)
    remote_url = remote_res.stdout.strip() if remote_res.returncode == 0 else ""

    errors: list[str] = []
    if current_branch != target_branch:
        errors.append(
            f"Current branch is '{current_branch}', expected '{target_branch}'. "
            f"Switch to '{target_branch}' or pass --branch {current_branch}."
        )
    if dirty_files and not allow_dirty:
        errors.append(
            f"Working tree is not clean ({len(dirty_files)} modified/untracked path(s)). "
            "Commit or stash your changes before deploying."
        )

    return {
        "ok": len(errors) == 0,
        "branch": current_branch,
        "expected_branch": target_branch,
        "commit": commit_sha,
        "short_commit": commit_sha[:7] if commit_sha else "",
        "commit_subject": commit_subject,
        "remote": remote_url,
        "dirty_count": len(dirty_files),
        "dirty_sample": dirty_files[:10],
        "error": " | ".join(errors) if errors else None,
    }


def bump_package_version(targets: list[str], version: str, dry_run: bool) -> dict[str, Any]:
    if not re.fullmatch(r"\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?", version):
        return {"ok": False, "error": f"Invalid semver version: {version}"}
    updated: list[str] = []
    for target in targets:
        pkg_dir = "backend" if target == "api" else "frontend"
        pkg_path = REPO_ROOT / pkg_dir / "package.json"
        if not pkg_path.exists():
            return {"ok": False, "error": f"Missing {pkg_path}"}
        data = json.loads(pkg_path.read_text(encoding="utf-8"))
        if data.get("version") != version:
            if not dry_run:
                data["version"] = version
                pkg_path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
            updated.append(f"{pkg_dir}/package.json")
    return {"ok": True, "version": version, "updated": updated, "dry_run": dry_run}


def run_local_checks(
    targets: list[str],
    skip_build: bool,
    skip_tests: bool,
    json_mode: bool,
) -> dict[str, Any]:
    results: dict[str, Any] = {"ok": True, "targets": {}}
    npm = npm_cmd()
    for target in targets:
        subdir = "backend" if target == "api" else "frontend"
        cwd = REPO_ROOT / subdir
        steps: list[dict[str, Any]] = []
        target_ok = True

        if not skip_build:
            log(f"[checks] Building {subdir}...", json_mode)
            proc = run_cmd([npm, "run", "build"], cwd, timeout=600)
            ok = proc.returncode == 0
            steps.append(
                {
                    "step": "build",
                    "ok": ok,
                    "returncode": proc.returncode,
                    "error": _tail(proc.stderr + "\n" + proc.stdout, 2000) if not ok else None,
                }
            )
            if not ok:
                target_ok = False

        if target_ok and not skip_tests:
            log(f"[checks] Testing {subdir}...", json_mode)
            proc = run_cmd([npm, "test"], cwd, timeout=600)
            ok = proc.returncode == 0
            steps.append(
                {
                    "step": "test",
                    "ok": ok,
                    "returncode": proc.returncode,
                    "error": _tail(proc.stderr + "\n" + proc.stdout, 2000) if not ok else None,
                }
            )
            if not ok:
                target_ok = False

        results["targets"][target] = {"ok": target_ok, "steps": steps}
        if not target_ok:
            results["ok"] = False
            break
    return results


def push_to_github(branch: str, dry_run: bool, json_mode: bool) -> dict[str, Any]:
    if dry_run:
        log(f"[push] DRY-RUN: would run 'git push origin {branch}'", json_mode)
        return {"ok": True, "skipped": True, "reason": "dry_run", "branch": branch}
    log(f"[push] Pushing '{branch}' to origin...", json_mode)
    proc = run_cmd(["git", "push", "origin", branch], REPO_ROOT, timeout=120)
    ok = proc.returncode == 0
    return {
        "ok": ok,
        "branch": branch,
        "output": _tail((proc.stdout + "\n" + proc.stderr).strip(), 1000),
        "error": _tail(proc.stderr.strip(), 1000) if not ok else None,
    }


class RenderClient:
    def __init__(self, api_key: str) -> None:
        self.api_key = api_key

    def _request(
        self,
        method: str,
        path: str,
        body: dict[str, Any] | None = None,
        timeout: int = 30,
    ) -> Any:
        url = f"{RENDER_API_BASE}{path}"
        headers = {
            "Authorization": f"Bearer {self.api_key}",
            "Accept": "application/json",
            "User-Agent": "rower2backend-render-deploy/1.0",
        }
        data = None
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw.strip() else {}
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode("utf-8", errors="replace")
            raise RuntimeError(f"Render API {method} {path} -> HTTP {exc.code}: {detail}") from exc
        except urllib.error.URLError as exc:
            raise RuntimeError(f"Render API {method} {path} network error: {exc.reason}") from exc

    def list_services(self) -> list[dict[str, Any]]:
        payload = self._request("GET", "/services?limit=50")
        services: list[dict[str, Any]] = []
        if isinstance(payload, list):
            for item in payload:
                services.append(item.get("service", item))
        return services

    def get_service(self, service_id: str) -> dict[str, Any]:
        payload = self._request("GET", f"/services/{urllib.parse.quote(service_id)}")
        return payload.get("service", payload)

    def list_deploys(self, service_id: str, limit: int = 5) -> list[dict[str, Any]]:
        payload = self._request(
            "GET", f"/services/{urllib.parse.quote(service_id)}/deploys?limit={limit}"
        )
        deploys: list[dict[str, Any]] = []
        if isinstance(payload, list):
            for item in payload:
                deploys.append(item.get("deploy", item))
        return deploys

    def trigger_deploy(self, service_id: str, clear_cache: bool = False) -> dict[str, Any]:
        body: dict[str, Any] = {}
        if clear_cache:
            body["clearCache"] = "clear"
        payload = self._request(
            "POST", f"/services/{urllib.parse.quote(service_id)}/deploys", body=body
        )
        return payload.get("deploy", payload)

    def get_deploy(self, service_id: str, deploy_id: str) -> dict[str, Any]:
        payload = self._request(
            "GET",
            f"/services/{urllib.parse.quote(service_id)}/deploys/{urllib.parse.quote(deploy_id)}",
        )
        return payload.get("deploy", payload)

    def get_recent_logs(
        self, owner_id: str, service_id: str, limit: int = 50
    ) -> list[str] | None:
        if not owner_id:
            return None
        params = urllib.parse.urlencode(
            {
                "ownerId": owner_id,
                "resource": service_id,
                "limit": str(limit),
                "direction": "backward",
            }
        )
        try:
            payload = self._request("GET", f"/logs?{params}")
        except RuntimeError:
            return None
        logs = payload.get("logs") if isinstance(payload, dict) else None
        if not isinstance(logs, list):
            return None
        lines = [
            f"{entry.get('timestamp', '')} {entry.get('message', '')}".strip()
            for entry in reversed(logs)
            if isinstance(entry, dict)
        ]
        return lines


def resolve_service(
    client: RenderClient,
    target: str,
    explicit_id: str | None,
    service_name: str,
    all_services: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    if explicit_id:
        svc = client.get_service(explicit_id)
    else:
        services = all_services if all_services is not None else client.list_services()
        svc = next((s for s in services if s.get("name") == service_name), None)
        if svc is None:
            raise RuntimeError(
                f"Render service '{service_name}' not found for target '{target}'. "
                f"Set RENDER_{'API' if target == 'api' else 'FRONTEND'}_SERVICE_ID in .env."
            )
    details = svc.get("serviceDetails") or {}
    return {
        "target": target,
        "id": svc.get("id", ""),
        "name": svc.get("name", service_name),
        "owner_id": svc.get("ownerId", ""),
        "type": svc.get("type", ""),
        "url": details.get("url", ""),
        "auto_deploy": svc.get("autoDeploy", ""),
    }


def _find_deploy_for_commit(
    client: RenderClient, service_id: str, commit_sha: str
) -> dict[str, Any] | None:
    deploys = client.list_deploys(service_id, limit=5)
    for dep in deploys:
        commit = dep.get("commit") or {}
        dep_sha = commit.get("id", "")
        if commit_sha and dep_sha and dep_sha.startswith(commit_sha[:7]):
            return dep
    return None


def deploy_service(
    client: RenderClient,
    service: dict[str, Any],
    commit_sha: str,
    detect_window_s: int,
    poll_interval_s: int,
    timeout_s: int,
    clear_cache: bool,
    json_mode: bool,
) -> dict[str, Any]:
    sid = service["id"]
    name = service["name"]
    result: dict[str, Any] = {
        "ok": False,
        "service_id": sid,
        "service_name": name,
        "url": service.get("url", ""),
        "triggered": False,
        "reused_auto_deploy": False,
        "deploy_id": None,
        "status": None,
        "commit": commit_sha,
    }

    # Check if Render auto-deploy already picked up this commit.
    chosen: dict[str, Any] | None = None
    deadline_detect = time.monotonic() + max(0, detect_window_s)
    if commit_sha:
        while True:
            chosen = _find_deploy_for_commit(client, sid, commit_sha)
            if chosen is not None:
                result["reused_auto_deploy"] = True
                log(
                    f"[render:{name}] Detected existing deploy {chosen.get('id')} "
                    f"for commit {commit_sha[:7]} (status={chosen.get('status')}).",
                    json_mode,
                )
                break
            if time.monotonic() >= deadline_detect:
                break
            time.sleep(min(3, max(1, poll_interval_s)))

    if chosen is None:
        log(f"[render:{name}] Triggering manual deploy...", json_mode)
        chosen = client.trigger_deploy(sid, clear_cache=clear_cache)
        result["triggered"] = True

    deploy_id = chosen.get("id")
    if not deploy_id:
        result["error"] = "Render API did not return a deploy ID."
        return result
    result["deploy_id"] = deploy_id

    status = str(chosen.get("status", "unknown"))
    result["status"] = status
    start = time.monotonic()
    while status not in TERMINAL_SUCCESS and status not in TERMINAL_FAILURE:
        if time.monotonic() - start > timeout_s:
            result["error"] = f"Timed out after {timeout_s}s waiting for deploy {deploy_id} (last status={status})."
            return result
        time.sleep(poll_interval_s)
        current = client.get_deploy(sid, deploy_id)
        new_status = str(current.get("status", "unknown"))
        if new_status != status:
            log(f"[render:{name}] Deploy {deploy_id}: {status} -> {new_status}", json_mode)
        status = new_status
        result["status"] = status

    if status in TERMINAL_SUCCESS:
        result["ok"] = True
        log(f"[render:{name}] Deploy {deploy_id} is LIVE.", json_mode)
    else:
        result["error"] = f"Deploy {deploy_id} finished with status '{status}'."
        logs = client.get_recent_logs(service.get("owner_id", ""), sid, limit=50)
        if logs:
            result["logs_tail"] = logs[-25:]
        log(f"[render:{name}] Deploy {deploy_id} FAILED ({status}).", json_mode)
    return result


def check_health(
    target: str,
    url: str,
    timeout_s: int = 90,
    json_mode: bool = False,
) -> dict[str, Any]:
    if not url:
        return {"ok": False, "error": f"No URL configured for {target}"}
    base = url.rstrip("/")
    check_url = f"{base}/health" if target == "api" else f"{base}/"
    deadline = time.monotonic() + timeout_s
    last_error: str | None = None
    last_status: int | None = None

    while time.monotonic() <= deadline:
        req = urllib.request.Request(
            check_url,
            headers={"User-Agent": "rower2backend-render-deploy/1.0"},
            method="GET",
        )
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                last_status = resp.status
                body = resp.read().decode("utf-8", errors="replace")
                if resp.status == 200:
                    if target == "api":
                        try:
                            payload = json.loads(body)
                            if payload.get("status") == "OK":
                                log(f"[health:{target}] OK ({check_url}) -> {payload}", json_mode)
                                return {
                                    "ok": True,
                                    "url": check_url,
                                    "http_status": resp.status,
                                    "payload": payload,
                                }
                            last_error = f"Unexpected health payload: {body[:300]}"
                        except json.JSONDecodeError:
                            last_error = f"Non-JSON response from /health: {body[:300]}"
                    else:
                        log(f"[health:{target}] OK ({check_url}) -> HTTP 200", json_mode)
                        return {"ok": True, "url": check_url, "http_status": resp.status}
                else:
                    last_error = f"HTTP {resp.status}"
        except urllib.error.HTTPError as exc:
            last_status = exc.code
            last_error = f"HTTP {exc.code}"
        except urllib.error.URLError as exc:
            last_error = str(exc.reason)
        time.sleep(5)

    return {
        "ok": False,
        "url": check_url,
        "http_status": last_status,
        "error": last_error or "Health check timed out",
    }


def _tail(text: str, limit: int) -> str:
    return text if len(text) <= limit else text[-limit:]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Push to GitHub and deploy rower API + frontend to Render.com."
    )
    parser.add_argument(
        "--only",
        choices=["api", "frontend"],
        help="Deploy only one target (default: api then frontend).",
    )
    parser.add_argument(
        "--parallel",
        action="store_true",
        help="Deploy API and frontend in parallel instead of sequentially.",
    )
    parser.add_argument(
        "--branch",
        default=None,
        help="Target Git branch (default: RENDER_BRANCH env or 'main').",
    )
    parser.add_argument(
        "--version",
        default=None,
        help="Optional semver to write to package.json before deploying.",
    )
    parser.add_argument(
        "--skip-build",
        action="store_true",
        help="Skip local npm run build checks.",
    )
    parser.add_argument(
        "--skip-tests",
        action="store_true",
        help="Skip local npm test checks.",
    )
    parser.add_argument(
        "--no-push",
        action="store_true",
        help="Skip git push (deploy current remote commit on Render).",
    )
    parser.add_argument(
        "--allow-dirty",
        action="store_true",
        help="Allow running even when the Git working tree has uncommitted changes.",
    )
    parser.add_argument(
        "--clear-cache",
        action="store_true",
        help="Pass clearCache=clear when triggering a manual Render deploy.",
    )
    parser.add_argument(
        "--detect-window",
        type=int,
        default=15,
        help="Seconds to wait for an auto-deploy created by git push (default: 15).",
    )
    parser.add_argument(
        "--poll-interval",
        type=int,
        default=10,
        help="Seconds between Render deploy status polls (default: 10).",
    )
    parser.add_argument(
        "--timeout",
        type=int,
        default=600,
        help="Maximum seconds to wait for each Render deploy (default: 600).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Validate git, local checks, and Render service resolution without pushing or deploying.",
    )
    parser.add_argument(
        "--status",
        action="store_true",
        help="Read-only check: show latest Render deploy status and live health.",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit a structured JSON summary on stdout.",
    )
    return parser.parse_args()


def format_telegram_summary(summary: dict[str, Any]) -> str:
    """Format a compact, UTF-8 summary suitable for Telegram messages."""
    mode_labels = {
        "deploy": "Deploy Render",
        "dry_run": "Deploy Render (DRY-RUN)",
        "status": "Statut Render",
    }
    title = mode_labels.get(summary.get("mode", "deploy"), "Deploy Render")
    overall = "OK" if summary.get("ok") else "ERREUR"
    lines: list[str] = [f"=== {title} ({overall}) ==="]

    if summary.get("error"):
        lines.append(f"Erreur : {summary['error']}")

    git_info = summary.get("git")
    if isinstance(git_info, dict):
        tag = "OK" if git_info.get("ok") else "ERREUR"
        short = git_info.get("short_commit") or "?"
        branch = git_info.get("branch") or "?"
        subject = git_info.get("commit_subject") or ""
        head = f"[GIT] {tag} — {branch} @ {short}"
        if subject:
            head += f" ({subject})"
        lines.append(f"\n{head}")
        if git_info.get("dirty_count"):
            lines.append(f"  Fichiers non propres : {git_info['dirty_count']}")

    checks = summary.get("checks")
    if isinstance(checks, dict):
        if checks.get("skipped"):
            lines.append("\n[CHECKS] IGNORÉS")
        else:
            tag = "OK" if checks.get("ok") else "ERREUR"
            lines.append(f"\n[CHECKS] {tag}")
            for target, info in (checks.get("targets") or {}).items():
                step_summary = ", ".join(
                    f"{s['step']}={'OK' if s['ok'] else 'KO'}"
                    for s in info.get("steps", [])
                )
                lines.append(f"  - {target}: {step_summary}")

    push_info = summary.get("push")
    if isinstance(push_info, dict):
        if push_info.get("skipped"):
            lines.append(f"\n[PUSH] IGNORÉ ({push_info.get('reason', 'skip')})")
        else:
            tag = "OK" if push_info.get("ok") else "ERREUR"
            lines.append(f"\n[PUSH] {tag} (origin/{push_info.get('branch', '?')})")

    deploy = summary.get("deploy")
    if isinstance(deploy, dict) and not deploy.get("skipped") and deploy:
        for target in summary.get("targets", list(deploy.keys())):
            dep = deploy.get(target)
            if not isinstance(dep, dict):
                continue
            tag = "OK" if dep.get("ok") else "ERREUR"
            via = "auto-deploy" if dep.get("reused_auto_deploy") else "manuel"
            dep_id = dep.get("deploy_id") or "?"
            status = dep.get("status") or "?"
            lines.append(f"\n[RENDER {target.upper()}] {tag} ({via}, {status})")
            lines.append(f"  ID : {dep_id}")
            if dep.get("error"):
                lines.append(f"  {dep['error']}")
            logs_tail = dep.get("logs_tail")
            if isinstance(logs_tail, list) and logs_tail:
                lines.append("  Logs :")
                for log_line in logs_tail[-5:]:
                    lines.append(f"    {log_line[:180]}")

    health = summary.get("health")
    if isinstance(health, dict) and not health.get("skipped") and health:
        lines.append("\n[HEALTH]")
        for target in summary.get("targets", list(health.keys())):
            hl = health.get(target)
            if not isinstance(hl, dict):
                continue
            if hl.get("skipped"):
                lines.append(f"  - {target}: IGNORÉ ({hl.get('reason', '')})")
            elif hl.get("ok"):
                lines.append(f"  - {target}: OK ({hl.get('url', '')})")
            else:
                lines.append(
                    f"  - {target}: ERREUR ({hl.get('url', '')}) — {hl.get('error', '')}"
                )

    return "\n".join(lines)


def emit(summary: dict[str, Any], json_mode: bool, exit_code: int) -> int:
    if json_mode:
        print(json.dumps(summary, indent=2, ensure_ascii=False))
    else:
        print(format_telegram_summary(summary))
    return exit_code


def main() -> int:
    load_dotenv(REPO_ROOT / ".env")
    args = parse_args()
    json_mode = args.json

    branch = args.branch or os.environ.get("RENDER_BRANCH") or DEFAULT_BRANCH
    targets = [args.only] if args.only else ["api", "frontend"]
    api_key = os.environ.get("RENDER_API_KEY", "").strip()
    api_service_name = os.environ.get("RENDER_API_SERVICE_NAME", DEFAULT_API_SERVICE_NAME)
    frontend_service_name = os.environ.get(
        "RENDER_FRONTEND_SERVICE_NAME", DEFAULT_FRONTEND_SERVICE_NAME
    )
    api_service_id = os.environ.get("RENDER_API_SERVICE_ID", "").strip() or None
    frontend_service_id = os.environ.get("RENDER_FRONTEND_SERVICE_ID", "").strip() or None
    env_api_url = os.environ.get("RENDER_API_URL", DEFAULT_API_URL).strip()
    env_frontend_url = os.environ.get("RENDER_FRONTEND_URL", "").strip()

    summary: dict[str, Any] = {
        "ok": False,
        "mode": "status" if args.status else ("dry_run" if args.dry_run else "deploy"),
        "targets": targets,
        "parallel": args.parallel,
        "git": None,
        "version": None,
        "checks": None,
        "push": None,
        "services": {},
        "deploy": {},
        "health": {},
    }

    # Read-only status mode
    if args.status:
        if not api_key:
            summary["error"] = "RENDER_API_KEY is missing in .env or environment."
            return emit(summary, json_mode, 1)
        try:
            client = RenderClient(api_key)
            all_services = client.list_services()
            for target in targets:
                svc = resolve_service(
                    client,
                    target,
                    api_service_id if target == "api" else frontend_service_id,
                    api_service_name if target == "api" else frontend_service_name,
                    all_services=all_services,
                )
                deploys = client.list_deploys(svc["id"], limit=1)
                latest = deploys[0] if deploys else None
                svc_url = (
                    env_api_url if target == "api" else (env_frontend_url or svc.get("url", ""))
                )
                summary["services"][target] = {
                    **svc,
                    "latest_deploy": {
                        "id": latest.get("id"),
                        "status": latest.get("status"),
                        "commit": (latest.get("commit") or {}).get("id"),
                        "created_at": latest.get("createdAt"),
                    }
                    if latest
                    else None,
                }
                summary["health"][target] = check_health(target, svc_url, timeout_s=20, json_mode=json_mode)
            summary["ok"] = all(h.get("ok") for h in summary["health"].values())
            return emit(summary, json_mode, 0 if summary["ok"] else 1)
        except Exception as exc:
            summary["error"] = str(exc)
            return emit(summary, json_mode, 1)

    # 1. Git checks (when --no-push is used, local uncommitted files won't be pushed)
    git_info = check_git(branch, allow_dirty=args.allow_dirty or args.no_push)
    summary["git"] = git_info
    if not git_info["ok"]:
        summary["error"] = git_info["error"]
        return emit(summary, json_mode, 1)
    commit_sha = git_info.get("commit", "")
    dirty_count = git_info.get("dirty_count", 0)
    if dirty_count:
        log(
            f"[git] Branch '{branch}' at {git_info.get('short_commit')} "
            f"(ignoring {dirty_count} dirty path(s)).",
            json_mode,
        )
    else:
        log(f"[git] Branch '{branch}' clean at {git_info.get('short_commit')}.", json_mode)

    # 2. Optional version bump
    if args.version:
        ver_info = bump_package_version(targets, args.version, dry_run=args.dry_run)
        summary["version"] = ver_info
        if not ver_info["ok"]:
            summary["error"] = ver_info["error"]
            return emit(summary, json_mode, 1)
        if ver_info["updated"] and not args.dry_run:
            summary["error"] = (
                f"Updated version in {', '.join(ver_info['updated'])} to {args.version}. "
                "Commit these changes before running deploy without --version."
            )
            return emit(summary, json_mode, 1)

    # 3. Local build & test checks
    if not (args.skip_build and args.skip_tests):
        checks = run_local_checks(targets, args.skip_build, args.skip_tests, json_mode)
        summary["checks"] = checks
        if not checks["ok"]:
            summary["error"] = "Local build/test checks failed. Push and deploy aborted."
            return emit(summary, json_mode, 1)
    else:
        summary["checks"] = {"ok": True, "skipped": True}

    # 4. Resolve Render services (early fail before pushing if API key/service invalid)
    client: RenderClient | None = None
    resolved: dict[str, dict[str, Any]] = {}
    if not api_key:
        if args.dry_run:
            summary["services"] = {
                "skipped": True,
                "reason": "RENDER_API_KEY not set (dry-run).",
            }
        else:
            summary["error"] = "RENDER_API_KEY is missing in .env or environment."
            return emit(summary, json_mode, 1)
    else:
        try:
            client = RenderClient(api_key)
            all_services = client.list_services()
            for target in targets:
                svc = resolve_service(
                    client,
                    target,
                    api_service_id if target == "api" else frontend_service_id,
                    api_service_name if target == "api" else frontend_service_name,
                    all_services=all_services,
                )
                resolved[target] = svc
                summary["services"][target] = svc
        except Exception as exc:
            summary["error"] = str(exc)
            return emit(summary, json_mode, 1)

    # 5. Git push
    if args.no_push:
        summary["push"] = {"ok": True, "skipped": True, "reason": "no_push", "branch": branch}
    else:
        push_info = push_to_github(branch, dry_run=args.dry_run, json_mode=json_mode)
        summary["push"] = push_info
        if not push_info["ok"]:
            summary["error"] = f"git push failed: {push_info.get('error')}"
            return emit(summary, json_mode, 1)

    if args.dry_run:
        summary["ok"] = True
        summary["deploy"] = {"skipped": True, "reason": "dry_run"}
        summary["health"] = {"skipped": True, "reason": "dry_run"}
        return emit(summary, json_mode, 0)

    # 6. Deploy & health check
    assert client is not None

    def run_target(target: str) -> tuple[dict[str, Any], dict[str, Any]]:
        svc = resolved[target]
        dep = deploy_service(
            client=client,
            service=svc,
            commit_sha=commit_sha,
            detect_window_s=0 if args.no_push else args.detect_window,
            poll_interval_s=args.poll_interval,
            timeout_s=args.timeout,
            clear_cache=args.clear_cache,
            json_mode=json_mode,
        )
        if not dep.get("ok"):
            return dep, {"ok": False, "skipped": True, "reason": "deploy_failed"}
        svc_url = env_api_url if target == "api" else (env_frontend_url or svc.get("url", ""))
        health = check_health(target, svc_url, timeout_s=90, json_mode=json_mode)
        return dep, health

    try:
        if args.parallel and len(targets) > 1:
            with concurrent.futures.ThreadPoolExecutor(max_workers=len(targets)) as pool:
                future_map = {pool.submit(run_target, t): t for t in targets}
                for future in concurrent.futures.as_completed(future_map):
                    target = future_map[future]
                    dep, health = future.result()
                    summary["deploy"][target] = dep
                    summary["health"][target] = health
        else:
            for target in targets:
                dep, health = run_target(target)
                summary["deploy"][target] = dep
                summary["health"][target] = health
                if not dep.get("ok") or not health.get("ok"):
                    summary["error"] = (
                        dep.get("error") or health.get("error") or f"Target '{target}' failed."
                    )
                    return emit(summary, json_mode, 1)
    except Exception as exc:
        summary["error"] = str(exc)
        return emit(summary, json_mode, 1)

    all_ok = all(d.get("ok") for d in summary["deploy"].values()) and all(
        h.get("ok") for h in summary["health"].values()
    )
    summary["ok"] = all_ok
    if not all_ok and not summary.get("error"):
        summary["error"] = "One or more deployments or health checks failed."
    return emit(summary, json_mode, 0 if all_ok else 1)


if __name__ == "__main__":
    raise SystemExit(main())
