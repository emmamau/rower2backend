"""Unit tests for tools/sync_and_release.py."""

from __future__ import annotations

import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

from tools.config import Settings, SourceReport, WorkoutItem
from tools.garmin_store_deployer import (
    default_release_notes,
    deploy_garmin_store,
    read_manifest_app_id,
)
from tools.sync_and_release import (
    MatchedPair,
    SessionWindow,
    bump_patch_version,
    find_latest_matching_pair,
    format_telegram_summary,
    main as sync_main,
    read_manifest_version,
    read_smartrow_window,
)


class TestSyncAndRelease(unittest.TestCase):
    def test_bump_patch_version(self) -> None:
        self.assertEqual(bump_patch_version("1.5.11"), "1.5.12")
        self.assertEqual(bump_patch_version("2.0.9"), "2.0.10")
        with self.assertRaises(ValueError):
            bump_patch_version("invalid")

    def test_read_manifest_version(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            mf = Path(tmp) / "manifest.xml"
            mf.write_text(
                '<iq:manifest><iq:application entry="RowerApp" version="1.5.11"/></iq:manifest>',
                encoding="utf-8",
            )
            self.assertEqual(read_manifest_version(mf), "1.5.11")

    def test_read_smartrow_window(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            csv_path = Path(tmp) / "smartRow.csv"
            csv_path.write_text(
                "Stroke (#),Second (#),Timestamp (UTC),Distance (m)\n"
                "1,3,2026-12-20T07:23:59Z,8\n"
                "2,60,2026-12-20T07:29:59Z,1000\n",
                encoding="utf-8",
            )
            win = read_smartrow_window(csv_path)
        self.assertIsNotNone(win)
        assert win is not None
        self.assertEqual(win.duration_s, 360.0)
        self.assertEqual(win.start_utc, datetime(2026, 12, 20, 7, 23, 59, tzinfo=timezone.utc))

    def test_find_latest_matching_pair(self) -> None:
        g_old = SessionWindow(
            "garmin",
            Path("g1.fit"),
            datetime(2026, 12, 19, 18, 55, 0, tzinfo=timezone.utc),
            datetime(2026, 12, 19, 19, 0, 0, tzinfo=timezone.utc),
            300.0,
        )
        g_new = SessionWindow(
            "garmin",
            Path("g2.fit"),
            datetime(2026, 12, 20, 7, 24, 16, tzinfo=timezone.utc),
            datetime(2026, 12, 20, 8, 11, 39, tzinfo=timezone.utc),
            2843.0,
        )
        s_new = SessionWindow(
            "smartrow",
            Path("s2.csv"),
            datetime(2026, 12, 20, 7, 23, 59, tzinfo=timezone.utc),
            datetime(2026, 12, 20, 8, 12, 23, tzinfo=timezone.utc),
            2904.0,
        )
        g_map = {Path("g1.fit"): g_old, Path("g2.fit"): g_new}
        s_map = {Path("s2.csv"): s_new}
        with (
            mock.patch("tools.sync_and_release.read_garmin_window", side_effect=lambda p: g_map.get(p)),
            mock.patch("tools.sync_and_release.read_smartrow_window", side_effect=lambda p: s_map.get(p)),
        ):
            pair = find_latest_matching_pair([Path("g1.fit"), Path("g2.fit")], [Path("s2.csv")])
        self.assertIsNotNone(pair)
        assert pair is not None
        self.assertEqual(pair.garmin.path, Path("g2.fit"))
        self.assertAlmostEqual(pair.start_diff_s, 17.0)
        self.assertGreater(pair.overlap_s, 2800.0)

    def test_format_telegram_summary(self) -> None:
        text = format_telegram_summary(
            {
                "ok": True,
                "fetch": [],
                "pair": {
                    "garmin_path": "data/garmin-20261220-0824.fit",
                    "smartrow_path": "data/smartRow-20261220-0823.csv",
                    "start_diff_s": 17.0,
                    "overlap_s": 2842.0,
                },
                "compare": {"ok": True, "applied": True, "highlights": ["Coût global : 0.407 -> 0.402"]},
                "build": {"ok": True, "version": "1.5.12", "device": "all", "artifact": "garmin/bin/RowerApp-1.5.12.iq"},
                "deploy": {
                    "ok": True,
                    "version": "1.5.12",
                    "dry_run": True,
                    "notes_fields_filled": 1,
                    "screenshot": "resultat/garmin_store_dry_run.png",
                },
            }
        )
        self.assertIn("Sync & Release Garmin (OK)", text)
        self.assertIn("Δdébut=17.0s", text)
        self.assertIn("BUILD v1.5.12", text)
        self.assertIn("DEPLOY STORE v1.5.12 (DRY-RUN)] OK", text)
        self.assertIn("Notes remplies (1 champ(s))", text)
        self.assertIn("resultat/garmin_store_dry_run.png", text)

    def test_read_manifest_app_id(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            mf = Path(tmp) / "manifest.xml"
            mf.write_text(
                '<iq:manifest><iq:application entry="RowerApp" id="113e6e24-097d-43c5-90fa-5b1f9b50f5d4" version="1.5.11"/></iq:manifest>',
                encoding="utf-8",
            )
            self.assertEqual(read_manifest_app_id(mf), "113e6e24-097d-43c5-90fa-5b1f9b50f5d4")

    def test_default_release_notes_contains_version(self) -> None:
        notes = default_release_notes("1.5.12")
        self.assertIn("v1.5.12", notes)

    def test_deploy_validation_errors(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            settings = Settings(
                garmin_email="",
                garmin_password="",
                garmin_token_dir=tmp_path / "garmin",
                smartrow_workouts_url="https://smartrow.fit/my-workouts/",
                smartrow_state_file=tmp_path / "smartrow.json",
                output_dir=tmp_path / "out",
                garmin_store_state_file=tmp_path / "store_state.json",
            )

            missing_res = deploy_garmin_store(settings, tmp_path / "missing.iq", "1.5.12")
            self.assertFalse(missing_res["ok"])
            self.assertIn("introuvable", missing_res["error"])

            prg_file = tmp_path / "RowerApp.prg"
            prg_file.write_bytes(b"prg")
            bad_ext = deploy_garmin_store(settings, prg_file, "1.5.12")
            self.assertFalse(bad_ext["ok"])
            self.assertIn(".iq", bad_ext["error"])

            iq_file = tmp_path / "RowerApp-1.5.12.iq"
            iq_file.write_bytes(b"iq")
            no_state = deploy_garmin_store(
                settings,
                iq_file,
                "1.5.12",
                app_id="113e6e24-097d-43c5-90fa-5b1f9b50f5d4",
            )
            self.assertFalse(no_state["ok"])
            self.assertIn("--login-garmin-store", no_state["error"])

    def _mock_pipeline_base(self):
        fake_pair = MatchedPair(
            SessionWindow(
                "garmin",
                Path("g.fit"),
                datetime(2026, 12, 20, 7, 24, 0, tzinfo=timezone.utc),
                datetime(2026, 12, 20, 8, 10, 0, tzinfo=timezone.utc),
                2760.0,
            ),
            SessionWindow(
                "smartrow",
                Path("s.csv"),
                datetime(2026, 12, 20, 7, 24, 10, tzinfo=timezone.utc),
                datetime(2026, 12, 20, 8, 10, 20, tzinfo=timezone.utc),
                2770.0,
            ),
            10.0,
            2750.0,
        )
        g_rep = SourceReport("garmin", ok=True, items=[WorkoutItem("garmin", "downloaded", path="g.fit")])
        s_rep = SourceReport("smartrow", ok=True, items=[WorkoutItem("smartrow", "downloaded", path="s.csv")])
        return g_rep, s_rep, fake_pair

    def test_main_deploys_by_default_and_passes_flags(self) -> None:
        g_rep, s_rep, fake_pair = self._mock_pipeline_base()
        with (
            mock.patch("tools.sync_and_release.fetch_garmin_workouts", return_value=g_rep),
            mock.patch("tools.sync_and_release.fetch_smartrow_workouts", return_value=s_rep),
            mock.patch("tools.sync_and_release.copy_items_to_dir"),
            mock.patch("tools.sync_and_release.find_latest_matching_pair", return_value=fake_pair),
            mock.patch("tools.sync_and_release.run_compare_apply", return_value={"ok": True, "applied": True}),
            mock.patch("tools.sync_and_release.read_manifest_version", return_value="1.5.11"),
            mock.patch(
                "tools.sync_and_release.run_garmin_build",
                return_value={"ok": True, "version": "1.5.12", "device": "all", "artifact": "garmin/bin/RowerApp-1.5.12.iq"},
            ),
            mock.patch(
                "tools.sync_and_release.deploy_garmin_store",
                return_value={"ok": True, "version": "1.5.12", "dry_run": True},
            ) as mock_deploy,
            mock.patch("builtins.print"),
        ):
            code = sync_main(["--dry-run-deploy", "--headful", "--release-notes", "Test notes"])
        self.assertEqual(code, 0)
        mock_deploy.assert_called_once()
        kwargs = mock_deploy.call_args.kwargs
        self.assertEqual(kwargs["version"], "1.5.12")
        self.assertEqual(kwargs["iq_path"], Path("garmin/bin/RowerApp-1.5.12.iq"))
        self.assertEqual(kwargs["release_notes"], "Test notes")
        self.assertTrue(kwargs["headful"])
        self.assertTrue(kwargs["dry_run"])

    def test_main_skips_deploy_with_no_deploy_or_device(self) -> None:
        g_rep, s_rep, fake_pair = self._mock_pipeline_base()
        for extra_args in (["--no-deploy"], ["--device", "fenix7"]):
            with (
                mock.patch("tools.sync_and_release.fetch_garmin_workouts", return_value=g_rep),
                mock.patch("tools.sync_and_release.fetch_smartrow_workouts", return_value=s_rep),
                mock.patch("tools.sync_and_release.copy_items_to_dir"),
                mock.patch("tools.sync_and_release.find_latest_matching_pair", return_value=fake_pair),
                mock.patch("tools.sync_and_release.run_compare_apply", return_value={"ok": True, "applied": True}),
                mock.patch("tools.sync_and_release.read_manifest_version", return_value="1.5.11"),
                mock.patch(
                    "tools.sync_and_release.run_garmin_build",
                    return_value={"ok": True, "version": "1.5.12", "device": "all", "artifact": "garmin/bin/RowerApp-1.5.12.iq"},
                ),
                mock.patch("tools.sync_and_release.deploy_garmin_store") as mock_deploy,
                mock.patch("builtins.print"),
            ):
                code = sync_main(extra_args)
            self.assertEqual(code, 0)
            mock_deploy.assert_not_called()

    def test_main_returns_error_when_deploy_fails(self) -> None:
        g_rep, s_rep, fake_pair = self._mock_pipeline_base()
        captured: list[str] = []
        with (
            mock.patch("tools.sync_and_release.fetch_garmin_workouts", return_value=g_rep),
            mock.patch("tools.sync_and_release.fetch_smartrow_workouts", return_value=s_rep),
            mock.patch("tools.sync_and_release.copy_items_to_dir"),
            mock.patch("tools.sync_and_release.find_latest_matching_pair", return_value=fake_pair),
            mock.patch("tools.sync_and_release.run_compare_apply", return_value={"ok": True, "applied": True}),
            mock.patch("tools.sync_and_release.read_manifest_version", return_value="1.5.11"),
            mock.patch(
                "tools.sync_and_release.run_garmin_build",
                return_value={"ok": True, "version": "1.5.12", "device": "all", "artifact": "garmin/bin/RowerApp-1.5.12.iq"},
            ),
            mock.patch(
                "tools.sync_and_release.deploy_garmin_store",
                return_value={"ok": False, "version": "1.5.12", "error": "Session expirée", "screenshot": "resultat/err.png"},
            ),
            mock.patch("builtins.print", side_effect=lambda s: captured.append(s)),
        ):
            code = sync_main(["--json"])
        self.assertEqual(code, 1)
        self.assertIn('"ok": false', captured[0])
        self.assertIn("garmin/bin/RowerApp-1.5.12.iq", captured[0])
        self.assertIn("Session expirée", captured[0])


if __name__ == "__main__":
    unittest.main()
