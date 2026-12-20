"""Unit tests for tools/deploy_render.py."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from deploy_render import format_telegram_summary


class FormatTelegramSummaryTests(unittest.TestCase):
    def test_success_deploy_summary(self) -> None:
        summary = {
            "ok": True,
            "mode": "deploy",
            "targets": ["api", "frontend"],
            "git": {
                "ok": True,
                "branch": "main",
                "short_commit": "abc1234",
                "commit_subject": "feat: add leaderboard cache",
                "dirty_count": 0,
            },
            "checks": {
                "ok": True,
                "targets": {
                    "api": {"ok": True, "steps": [{"step": "build", "ok": True}, {"step": "test", "ok": True}]},
                    "frontend": {"ok": True, "steps": [{"step": "build", "ok": True}, {"step": "test", "ok": True}]},
                },
            },
            "push": {"ok": True, "skipped": True, "reason": "no_push", "branch": "main"},
            "deploy": {
                "api": {
                    "ok": True,
                    "deploy_id": "dep-api-1",
                    "status": "live",
                    "reused_auto_deploy": False,
                },
                "frontend": {
                    "ok": True,
                    "deploy_id": "dep-fe-1",
                    "status": "live",
                    "reused_auto_deploy": True,
                },
            },
            "health": {
                "api": {"ok": True, "url": "https://rower-api-service.onrender.com/health"},
                "frontend": {"ok": True, "url": "https://rower-dashboard-frontend.onrender.com/"},
            },
        }
        text = format_telegram_summary(summary)
        self.assertIn("=== Deploy Render (OK) ===", text)
        self.assertIn("main @ abc1234 (feat: add leaderboard cache)", text)
        self.assertIn("[PUSH] IGNORÉ (no_push)", text)
        self.assertIn("[RENDER API] OK (manuel, live)", text)
        self.assertIn("[RENDER FRONTEND] OK (auto-deploy, live)", text)
        self.assertIn("https://rower-api-service.onrender.com/health", text)

    def test_failure_includes_error_and_logs_tail(self) -> None:
        summary = {
            "ok": False,
            "mode": "deploy",
            "targets": ["api", "frontend"],
            "error": "Deploy dep-api-2 finished with status 'build_failed'.",
            "deploy": {
                "api": {
                    "ok": False,
                    "deploy_id": "dep-api-2",
                    "status": "build_failed",
                    "reused_auto_deploy": False,
                    "error": "Deploy dep-api-2 finished with status 'build_failed'.",
                    "logs_tail": ["error TS2304: Cannot find name 'foo'"],
                }
            },
            "health": {
                "api": {"ok": False, "skipped": True, "reason": "deploy_failed"},
            },
        }
        text = format_telegram_summary(summary)
        self.assertIn("=== Deploy Render (ERREUR) ===", text)
        self.assertIn("build_failed", text)
        self.assertIn("TS2304", text)


if __name__ == "__main__":
    unittest.main()
