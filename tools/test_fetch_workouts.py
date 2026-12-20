"""Unit tests for the modular workout fetcher package."""

from __future__ import annotations

import io
import json
import os
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

from tools.config import (
    Settings,
    SourceReport,
    WorkoutItem,
    format_duration,
    load_settings,
)
from tools.fetch_workouts import copy_items_to_dir, format_text_summary, main
from tools.garmin_fetcher import (
    build_garmin_filename,
    extract_fit_from_zip,
    fetch_garmin_workouts,
    is_rowing_activity,
    parse_garmin_start_time,
)
from tools.smartrow_fetcher import (
    build_smartrow_filename,
    extract_duration_text,
    fetch_smartrow_workouts,
    parse_smartrow_timestamp,
)


class TestConfig(unittest.TestCase):
    def test_format_duration(self) -> None:
        self.assertEqual(format_duration(None), "n/a")
        self.assertEqual(format_duration(125), "02:05")
        self.assertEqual(format_duration(3723), "01:02:03")

    def test_load_settings_reads_env(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env_file = Path(tmp) / ".env"
            env_file.write_text(
                "GARMIN_EMAIL=test@example.com\n"
                "OUTPUT_DIR=./custom_out\n",
                encoding="utf-8",
            )
            with mock.patch.dict(os.environ, {}, clear=True):
                settings = load_settings(env_path=env_file)
        self.assertEqual(settings.garmin_email, "test@example.com")
        self.assertTrue(settings.output_dir.parts[-1] == "custom_out")


class TestGarminHelpers(unittest.TestCase):
    def test_is_rowing_activity(self) -> None:
        self.assertTrue(is_rowing_activity({"activityType": {"typeKey": "indoor_rowing"}}))
        self.assertTrue(is_rowing_activity({"activityType": {"typeKey": "rowing_v2"}}))
        self.assertFalse(is_rowing_activity({"activityType": {"typeKey": "running"}}))
        self.assertFalse(is_rowing_activity({}))

    def test_filename_and_start_time(self) -> None:
        act = {"activityId": 123456789, "startTimeLocal": "2026-12-19 19:40:15"}
        stamp, display = parse_garmin_start_time(act)
        self.assertEqual(stamp, "20261219-1940")
        self.assertEqual(display, "2026-12-19 19:40:15")
        self.assertEqual(
            build_garmin_filename(act),
            "garmin-20261219-1940.fit",
        )

    def test_extract_fit_from_zip(self) -> None:
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as zf:
            zf.writestr("12345.fit", b"FITDATA")
        self.assertEqual(extract_fit_from_zip(buf.getvalue()), b"FITDATA")

    def test_extract_fit_from_raw_fit(self) -> None:
        raw = b"\x0e\x10\x00\x00\x00\x00\x00\x00.FITrest"
        self.assertEqual(extract_fit_from_zip(raw), raw)

    def test_extract_fit_missing_raises(self) -> None:
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as zf:
            zf.writestr("readme.txt", b"no fit here")
        with self.assertRaises(ValueError):
            extract_fit_from_zip(buf.getvalue())

    def test_fetch_garmin_missing_tokens_reports_error(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            settings = Settings(
                garmin_email="",
                garmin_password="",
                garmin_token_dir=Path(tmp) / "missing_tokens",
                smartrow_workouts_url="https://smartrow.fit/my-workouts/",
                smartrow_state_file=Path(tmp) / "state.json",
                output_dir=Path(tmp) / "out",
            )
            report = fetch_garmin_workouts(settings, limit=2)
        self.assertFalse(report.ok)
        self.assertIn("--login-garmin", report.error or "")


class TestSmartRowHelpers(unittest.TestCase):
    def test_parse_timestamps(self) -> None:
        self.assertEqual(
            parse_smartrow_timestamp("2026-12-19 19:40:22"),
            ("20261219-1940", "2026-12-19 19:40:22"),
        )
        self.assertEqual(
            parse_smartrow_timestamp("smartRow-20261219-1940.csv"),
            ("20261219-1940", "2026-12-19 19:40:00"),
        )
        self.assertEqual(
            parse_smartrow_timestamp("19/12/2026 19:40"),
            ("20261219-1940", "2026-12-19 19:40:00"),
        )
        self.assertEqual(
            parse_smartrow_timestamp("19 Dec 2026 19:40"),
            ("20261219-1940", "2026-12-19 19:40:00"),
        )
        self.assertEqual(
            parse_smartrow_timestamp("Dec 20, 2026 8:23 AM\t10000m\t48:27.15"),
            ("20261220-0823", "2026-12-20 08:23:00"),
        )
        self.assertEqual(
            parse_smartrow_timestamp("Dec 19, 2026 7:55 PM\t1000m\t05:15.46"),
            ("20261219-1955", "2026-12-19 19:55:00"),
        )
        self.assertEqual(build_smartrow_filename("20261219-1940"), "smartRow-20261219-1940.csv")

    def test_extract_duration_text(self) -> None:
        self.assertEqual(extract_duration_text("19 Dec 2026 19:40  00:32:15  7500m"), "00:32:15")
        self.assertEqual(extract_duration_text("19 Dec 2026 19:40  32:15  7500m"), "32:15")

    def test_fetch_smartrow_missing_state_reports_error(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            settings = Settings(
                garmin_email="",
                garmin_password="",
                garmin_token_dir=Path(tmp) / "garmin",
                smartrow_workouts_url="https://smartrow.fit/my-workouts/",
                smartrow_state_file=Path(tmp) / "missing_state.json",
                output_dir=Path(tmp) / "out",
            )
            report = fetch_smartrow_workouts(settings, limit=2)
        self.assertFalse(report.ok)
        self.assertIn("--login-smartrow", report.error or "")


class TestCLI(unittest.TestCase):
    def test_format_text_summary(self) -> None:
        report = SourceReport(
            source="garmin",
            ok=True,
            items=[
                WorkoutItem(
                    source="garmin",
                    status="downloaded",
                    date="2026-12-19 19:40:15",
                    duration="32:15",
                    path="data/latest/garmin-20261219-1940.fit",
                    copied_path="data/garmin-20261219-1940.fit",
                )
            ],
        )
        text = format_text_summary([report], compare_result=(True, 0, "ok"))
        self.assertIn("[GARMIN]", text)
        self.assertIn("OK (téléchargé)", text)
        self.assertIn("garmin-20261219-1940.fit", text)
        self.assertIn("Copié   : data/garmin-20261219-1940.fit", text)
        self.assertIn("[COMPARE] Statut : OK (code 0)", text)

    def test_copy_items_to_dir(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src_dir = Path(tmp) / "latest"
            dst_dir = Path(tmp) / "data"
            src_dir.mkdir()
            src_file = src_dir / "garmin-20261219-1940.fit"
            src_file.write_bytes(b"FIT")
            report = SourceReport(
                source="garmin",
                ok=True,
                items=[
                    WorkoutItem(
                        source="garmin",
                        status="downloaded",
                        path=str(src_file),
                    )
                ],
            )
            copy_items_to_dir([report], dst_dir)
            copied = dst_dir / "garmin-20261219-1940.fit"
            self.assertTrue(copied.exists())
            self.assertEqual(copied.read_bytes(), b"FIT")
            self.assertEqual(report.items[0].copied_path, str(copied))

    def test_main_run_compare_flag(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fake_settings = Settings(
                garmin_email="",
                garmin_password="",
                garmin_token_dir=Path(tmp) / "garmin",
                smartrow_workouts_url="https://smartrow.fit/my-workouts/",
                smartrow_state_file=Path(tmp) / "state.json",
                output_dir=Path(tmp) / "out",
                copy_to_dir=Path(tmp) / "data",
            )
            ok_report = SourceReport(source="garmin", ok=True, items=[])
            buf = io.StringIO()
            with (
                mock.patch("tools.fetch_workouts.load_settings", return_value=fake_settings),
                mock.patch("tools.fetch_workouts.fetch_garmin_workouts", return_value=ok_report),
                mock.patch("tools.fetch_workouts.run_compare_script", return_value=(True, 0, "done")) as mock_cmp,
            ):
                with redirect_stdout(buf):
                    code = main(["--source", "garmin", "--run-compare", "--json"])
            self.assertEqual(code, 0)
            mock_cmp.assert_called_once()
            payload = json.loads(buf.getvalue())
            self.assertTrue(payload["compare"]["ok"])

    def test_main_json_missing_sessions_returns_1(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fake_settings = Settings(
                garmin_email="",
                garmin_password="",
                garmin_token_dir=Path(tmp) / "garmin",
                smartrow_workouts_url="https://smartrow.fit/my-workouts/",
                smartrow_state_file=Path(tmp) / "state.json",
                output_dir=Path(tmp) / "out",
            )
            buf = io.StringIO()
            with mock.patch("tools.fetch_workouts.load_settings", return_value=fake_settings):
                with redirect_stdout(buf):
                    code = main(["--source", "all", "--json"])
            self.assertEqual(code, 1)
            payload = json.loads(buf.getvalue())
            self.assertFalse(payload["ok"])
            self.assertEqual(len(payload["sources"]), 2)


if __name__ == "__main__":
    unittest.main()
