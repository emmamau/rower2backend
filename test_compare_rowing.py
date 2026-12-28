#!/usr/bin/env python3
"""Tests unitaires et d'intégration pour compare_rowing.py (FIT & CSV)."""

from __future__ import annotations

import json
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import numpy as np
import pandas as pd

import compare_rowing as cr

DATA_DIR = Path(__file__).parent / "data"
SMARTROW_FIT = (
    DATA_DIR / "smartRow.fit"
    if (DATA_DIR / "smartRow.fit").exists()
    else next(iter(sorted(DATA_DIR.glob("smartRow*.fit"))), DATA_DIR / "smartRow.fit")
)
GARMIN_FIT = (
    DATA_DIR / "garmin.fit"
    if (DATA_DIR / "garmin.fit").exists()
    else next(iter(sorted(DATA_DIR.glob("garmin*.fit"))), DATA_DIR / "garmin.fit")
)
ESTIMATOR_MC = Path(__file__).parent / "garmin" / "source" / "WristRowerEstimator.mc"


class TestFitLoading(unittest.TestCase):
    @unittest.skipUnless(SMARTROW_FIT.exists(), "data/smartRow.fit absent")
    def test_load_smartrow_fit(self) -> None:
        df, meta = cr.load_smartrow(SMARTROW_FIT)
        self.assertEqual(meta["format"], "FIT")
        self.assertGreater(len(df), 200)
        self.assertAlmostEqual(meta["raw_total_distance_m"], 2000.0, places=1)
        self.assertAlmostEqual(meta["raw_total_strokes"], len(df), places=1)

        # Champs natifs & dérivés attendus
        for col in ("timestamp", "spm", "power_w", "distance_m", "pace_s", "stroke_work_j", "stroke_count"):
            self.assertIn(col, df.columns)

        self.assertTrue(str(meta["columns_mapped"]["pace_s"]).startswith("derived:"))
        self.assertTrue(str(meta["columns_mapped"]["stroke_work_j"]).startswith("derived:"))
        self.assertEqual(meta["columns_mapped"]["stroke_count"], "derived: 1_record_per_stroke")

        # Vérifier cohérence physique de l'allure dérivée sur puissance positive
        pos = df[df["power_w"] > 0]
        expected_pace = 500.0 * ((2.80 / pos["power_w"]) ** (1.0 / 3.0))
        np.testing.assert_allclose(pos["pace_s"].to_numpy(), expected_pace.to_numpy(), rtol=1e-5)

        # Vérifier cohérence du travail cumulé avec session.total_work (~73177 J)
        if meta.get("fit_session") and "total_work" in meta["fit_session"]:
            self.assertAlmostEqual(
                float(df["stroke_work_j"].dropna().sum()),
                float(meta["fit_session"]["total_work"]),
                delta=1500.0,
            )

    @unittest.skipUnless(GARMIN_FIT.exists(), "data/garmin.fit absent")
    def test_load_garmin_fit_prefers_dev_fields(self) -> None:
        df, meta = cr.load_garmin(GARMIN_FIT)
        self.assertEqual(meta["format"], "FIT")
        self.assertGreater(len(df), 400)
        # DevField 'distance' doit l'emporter sur le Field natif (= 0.0)
        self.assertGreater(meta["raw_total_distance_m"], 1900.0)
        self.assertGreater(meta["raw_total_strokes"], 200.0)
        self.assertIn("heart_rate_bpm", df.columns)
        self.assertGreater(df["heart_rate_bpm"].median(), 50.0)


class TestCsvBackwardCompatibility(unittest.TestCase):
    def test_load_synthetic_csv_and_utc_alignment(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            sr_csv = tmp / "smartrow.csv"
            gm_csv = tmp / "garmin.csv"

            times = pd.date_range("2026-12-13T12:00:00Z", periods=60, freq="2s")
            spm = 24.0 + 3.0 * np.sin(np.linspace(0, 4 * np.pi, len(times)))
            power = 110.0 + 15.0 * np.sin(np.linspace(0, 4 * np.pi, len(times)))
            dist = np.linspace(8.0, 480.0, len(times))
            sr_df_in = pd.DataFrame({
                "Timestamp (UTC)": [t.isoformat() for t in times],
                "Stroke rate (SPM)": np.round(spm, 1),
                "Stroke (#)": np.arange(1, len(times) + 1),
                "Actual power (W)": np.round(power, 1),
                "Actual split (s)": np.round(500.0 * ((2.80 / power) ** (1.0 / 3.0)), 2),
                "Distance (m)": np.round(dist, 1),
                "Work (J)": np.round(power * 60.0 / spm, 1),
                "Stroke length": np.full(len(times), 1.06),
                "Peak force (N)": np.full(len(times), 380.0),
            })
            sr_df_in.to_csv(sr_csv, sep=";", decimal=",", index=False)

            gm_times = pd.date_range("2026-12-13T12:00:04Z", periods=110, freq="1s")
            t_gm = (gm_times - times[0]).total_seconds().to_numpy()
            t_sr = (times - times[0]).total_seconds().to_numpy()
            gm_spm = np.interp(t_gm, t_sr, spm)
            gm_power = np.interp(t_gm, t_sr, power) * 1.15
            gm_dist = np.interp(t_gm, t_sr, dist) * 1.05
            gm_df_in = pd.DataFrame({
                "timestamp": [t.isoformat() for t in gm_times],
                "x_stroke_rate_0_9": np.round(gm_spm, 1),
                "x_stroke_count_0_12": np.round(np.interp(t_gm, t_sr, np.arange(1, len(times) + 1)), 0),
                "x_power_0_8": np.round(gm_power, 1),
                "x_instant_pace_0_10": np.round(500.0 * ((2.80 / gm_power) ** (1.0 / 3.0)), 1),
                "x_distance_0_11": np.round(gm_dist, 1),
                "x_stroke_force_0_13": np.full(len(gm_times), 410.0),
                "x_stroke_work_0_14": np.round(gm_power * 60.0 / gm_spm, 1),
                "x_handle_length_0_15": np.full(len(gm_times), 112.0),
                "x_stroke_quality_0_16": np.zeros(len(gm_times)),
            })
            gm_df_in.to_csv(gm_csv, sep=",", index=False)

            sr_df, sr_meta = cr.load_smartrow(sr_csv)
            gm_df, gm_meta = cr.load_garmin(gm_csv)
            self.assertIn("CSV", sr_meta["format"])
            self.assertIn("CSV", gm_meta["format"])
            self.assertAlmostEqual(float(sr_df["stroke_length_cm"].median()), 106.0, places=1)

            sync = cr.estimate_optimal_lag(sr_df, gm_df, max_lag_s=10, align_mode="auto")
            self.assertEqual(sync["align_mode_used"], "utc")
            self.assertGreater(sync["r_at_best_lag_steady"], 0.95)
            self.assertLessEqual(abs(sync["best_lag_s"]), 1)

            aligned = cr.align_series(sr_df, gm_df, lag_s=sync["recommended_lag_s"], align_mode=sync["align_mode_used"])
            sim = cr.simulate_wrist_improvements(aligned)
            self.assertEqual(sim["status"], "ok")
            self.assertEqual(len(sim["variants"]), 6)
            self.assertIn("calibration", sim)
            self.assertIn("recommended_constants", sim["calibration"])


class TestEstimatorParsingAndApply(unittest.TestCase):
    @unittest.skipUnless(ESTIMATOR_MC.exists(), "WristRowerEstimator.mc absent")
    def test_load_estimator_constants_from_mc(self) -> None:
        algo, meta = cr.load_estimator_constants(ESTIMATOR_MC)
        self.assertEqual(meta["status"], "parsed_from_mc")
        self.assertGreaterEqual(meta["parsed_count"], 15)
        self.assertIn("POWER_CALIBRATION_FACTOR", meta["parsed_keys"])
        self.assertIn("CAL_REF_BOAT_SPEED_MS", meta["parsed_keys"])
        self.assertIn("AEFF_SESSION_BASE_ALPHA", meta["parsed_keys"])
        self.assertGreater(algo["POWER_CALIBRATION_FACTOR"], 0.1)

    @unittest.skipUnless(ESTIMATOR_MC.exists(), "WristRowerEstimator.mc absent")
    def test_apply_calibration_to_mc_copy(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            mc_copy = Path(tmpdir) / "WristRowerEstimator.mc"
            shutil.copy2(ESTIMATOR_MC, mc_copy)
            updates = {
                "POWER_CALIBRATION_FACTOR": 0.612,
                "CAL_REF_BOAT_SPEED_MS": 4.015,
                "CAL_SPM_EXP": 0.480,
                "CAL_ACCEL_EXP": 0.045,
                "AEFF_SESSION_BASE_ALPHA": 0.0150,
            }
            changed = cr.apply_calibration_to_mc(mc_copy, updates)
            self.assertEqual(set(changed.keys()), set(updates.keys()))

            reloaded, meta = cr.load_estimator_constants(mc_copy)
            self.assertEqual(meta["status"], "parsed_from_mc")
            for k, v in updates.items():
                self.assertAlmostEqual(reloaded[k], v, places=4)


class TestAlignmentAndEndToEndFit(unittest.TestCase):
    @unittest.skipUnless(SMARTROW_FIT.exists() and GARMIN_FIT.exists(), "Fichiers FIT de test absents")
    def test_utc_mode_raises_without_overlap_and_auto_falls_back_to_relative(self) -> None:
        sr_df, _ = cr.load_smartrow(SMARTROW_FIT)
        gm_df, _ = cr.load_garmin(GARMIN_FIT)
        # Simuler une absence totale de chevauchement UTC (+2h) pour tester le repli relatif
        gm_shifted = gm_df.copy()
        gm_shifted["timestamp"] = gm_shifted["timestamp"] + pd.Timedelta(hours=2)

        with self.assertRaises(ValueError):
            cr.estimate_optimal_lag(sr_df, gm_shifted, align_mode="utc")

        sync = cr.estimate_optimal_lag(sr_df, gm_shifted, align_mode="auto")
        self.assertEqual(sync["align_mode_used"], "relative")
        self.assertEqual(sync["utc_overlap_s"], 0.0)

    @unittest.skipUnless(SMARTROW_FIT.exists() and GARMIN_FIT.exists(), "Fichiers FIT de test absents")
    def test_main_end_to_end_fit_to_fit_json(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            out_json = Path(tmpdir) / "results.json"
            rc = cr.main([
                "--smartrow", str(SMARTROW_FIT),
                "--garmin", str(GARMIN_FIT),
                "--json-out", str(out_json),
            ])
            self.assertEqual(rc, 0)
            self.assertTrue(out_json.exists())

            payload = json.loads(out_json.read_text(encoding="utf-8"))
            self.assertEqual(payload["smartrow_meta"]["format"], "FIT")
            self.assertEqual(payload["garmin_meta"]["format"], "FIT")
            self.assertIn(payload["sync_info"]["align_mode_used"], ("utc", "relative"))
            self.assertEqual(payload["metrics"]["global"]["power_w"]["status"], "ok")
            self.assertEqual(payload["metrics"]["global"]["distance_m"]["status"], "ok")
            self.assertEqual(payload["metrics"]["global"]["peak_force_n"]["status"], "absent")
            self.assertEqual(payload["simulations"]["status"], "ok")
            self.assertGreaterEqual(len(payload["simulations"]["variants"]), 6)
            cal = payload["simulations"]["calibration"]
            self.assertLess(cal["optimizer_loss"], cal["raw_garmin_loss"])
            self.assertLessEqual(cal["optimizer_loss"], cal["current_mc_loss"])
            for k in (
                "POWER_CALIBRATION_FACTOR",
                "CAL_REF_BOAT_SPEED_MS",
                "CAL_SPM_EXP",
                "CAL_ACCEL_EXP",
                "AEFF_SESSION_BASE_ALPHA",
            ):
                self.assertIn(k, cal["recommended_constants"])


class TestWristTraceAndShadowMode(unittest.TestCase):
    def test_load_garmin_with_wrist_trace_csv(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "garmin_trace.csv"
            ts = pd.date_range("2026-06-01T10:00:00Z", periods=20, freq="1s")
            df = pd.DataFrame({
                "timestamp": ts,
                "power": np.full(20, 145),
                "stroke_rate": np.full(20, 25),
                "distance": np.arange(20) * 3.8,
                "wrist_spm_x10": np.full(20, 253),
                "wrist_aeff": np.full(20, 580),
                "wrist_drive_impulse": np.full(20, 210),
                "wrist_drive_peak": np.full(20, 690),
                "wrist_drive_ms": np.full(20, 420),
                "wrist_tilt_deg": np.full(20, 35),
            })
            df.to_csv(p, index=False)

            gm_df, meta = cr.load_garmin(p)
            self.assertTrue(meta["has_wrist_trace"])
            self.assertEqual(len(meta["wrist_trace_columns"]), 6)
            self.assertAlmostEqual(float(gm_df["wrist_spm"].iloc[0]), 25.3, places=2)
            self.assertAlmostEqual(float(gm_df["wrist_aeff"].iloc[0]), 5.80, places=2)
            self.assertAlmostEqual(float(gm_df["wrist_drive_impulse"].iloc[0]), 2.10, places=2)
            self.assertAlmostEqual(float(gm_df["wrist_drive_peak"].iloc[0]), 6.90, places=2)
            self.assertAlmostEqual(float(gm_df["wrist_drive_ms"].iloc[0]), 420.0, places=1)
            self.assertAlmostEqual(float(gm_df["wrist_tilt_deg"].iloc[0]), 35.0, places=1)

    def test_shadow_fit_direct_sensors_6param_opt_and_ab(self) -> None:
        n = 120
        ts = pd.date_range("2026-06-01T12:00:00Z", periods=n, freq="1s")
        # 3 zones: 20 SPM (40s), 25 SPM (40s), 30 SPM (40s)
        spm_true = np.concatenate([np.full(40, 20.5), np.full(40, 25.4), np.full(40, 30.2)])
        drive_ms = np.concatenate([np.full(40, 480.0), np.full(40, 420.0), np.full(40, 360.0)])
        impulse = np.concatenate([np.full(40, 2.00), np.full(40, 2.35), np.full(40, 2.70)])
        peak = np.concatenate([np.full(40, 5.20), np.full(40, 6.40), np.full(40, 7.80)])
        tilt = np.concatenate([np.full(40, 28.0), np.full(40, 34.0), np.full(40, 40.0)])
        aeff_true = 0.55 * (impulse / (drive_ms / 1000.0)) + 0.45 * peak
        sr_power = np.round(115.0 * ((spm_true / 24.0) ** 1.65) * ((aeff_true / 5.60) ** 0.30))
        sr_pace = np.round(500.0 * ((2.80 / sr_power) ** (1.0 / 3.0)))
        sr_speed = (sr_power / 2.80) ** (1.0 / 3.0)
        sr_dist = np.cumsum(sr_speed)

        raw_fit_df = pd.DataFrame({
            "timestamp": ts,
            "power": sr_power,
            "stroke_rate": np.round(spm_true),
            "instant_pace": sr_pace,
            "distance": sr_dist,
            "stroke_count": np.cumsum(spm_true / 60.0),
            "wrist_spm_x10": np.round(spm_true * 10.0),
            "wrist_aeff": np.round(aeff_true * 100.0),
            "wrist_drive_impulse": np.round(impulse * 100.0),
            "wrist_drive_peak": np.round(peak * 100.0),
            "wrist_drive_ms": drive_ms,
            "wrist_tilt_deg": tilt,
        })

        algo, _ = cr.load_estimator_constants(ESTIMATOR_MC)
        with mock.patch.object(cr, "_load_fit_records", return_value=(raw_fit_df, {})):
            sr_df, sr_meta, gm_df, gm_meta = cr.load_shadow_fit(Path("fake_shadow.fit"), algo=algo)

        self.assertIn("SHADOW", sr_meta["format"])
        self.assertTrue(gm_meta["has_wrist_trace"])
        aligned = cr.align_series(sr_df, gm_df, lag_s=0, align_mode="utc")
        sim = cr.simulate_wrist_improvements(aligned, algo=algo)

        self.assertEqual(sim["status"], "ok")
        self.assertEqual(sim["aeff_stats"]["aeff_source"], "direct_wrist_sensor")
        corrs = sim["aeff_stats"]["sensor_correlations"]
        for s_key in ("wrist_spm", "wrist_aeff", "wrist_drive_impulse", "wrist_drive_peak", "wrist_mean_accel", "wrist_drive_ms", "wrist_tilt_deg"):
            self.assertIn(s_key, corrs)
        # 6 base variants (0..5) + Variant 6 A/B (drive/tilt) + Variant 8 A/B (impulse_absolute)
        self.assertEqual(len(sim["variants"]), 8)
        cal = sim["calibration"]
        self.assertIn("DRIVE_MEAN_ACCEL_WEIGHT", cal["recommended_constants"])
        self.assertLess(cal["optimizer_loss"], cal["current_mc_loss"])

        # Verify --apply also updates DRIVE_MEAN_ACCEL_WEIGHT cleanly
        with tempfile.TemporaryDirectory() as tmp:
            mc_copy = Path(tmp) / "WristRowerEstimator.mc"
            mc_copy.write_text(ESTIMATOR_MC.read_text(encoding="utf-8"), encoding="utf-8")
            changed = cr.apply_calibration_to_mc(mc_copy, cal["recommended_constants"])
            self.assertIn("DRIVE_MEAN_ACCEL_WEIGHT", changed)
            reloaded, _ = cr.load_estimator_constants(mc_copy)
            self.assertAlmostEqual(
                reloaded["DRIVE_MEAN_ACCEL_WEIGHT"],
                cal["recommended_constants"]["DRIVE_MEAN_ACCEL_WEIGHT"],
                places=3,
            )

    def test_replay_wrist_estimator_25hz(self) -> None:
        # 10 synthetic rowing strokes at 24 SPM (period = 2.50 s, drive = 0.60 s) at 25 Hz
        rate = 25.0
        n = int(26.0 * rate)
        t = np.arange(n) / rate
        x = np.zeros(n, dtype=float)
        y = np.zeros(n, dtype=float)
        z = np.full(n, 1000.0, dtype=float)  # 1g gravity on Z
        for k in range(10):
            t_start = 1.0 + k * 2.5
            mask = (t >= t_start) & (t < t_start + 0.60)
            phase = (t[mask] - t_start) / 0.60
            # ~7 m/s^2 peak dynamic pull along X -> ~715 mG
            x[mask] = 750.0 * np.sin(np.pi * phase)

        accel_df = pd.DataFrame({"t_s": t, "x_mg": x, "y_mg": y, "z_mg": z})
        res = cr.replay_wrist_estimator_25hz(accel_df)
        self.assertEqual(res["status"], "ok")
        self.assertGreaterEqual(res["strokes_detected"], 8)
        self.assertAlmostEqual(res["mean_spm"], 24.0, delta=2.0)
        self.assertGreater(res["mean_aeff"], 2.0)


class TestMultiPairDiscoveryAndAggregation(unittest.TestCase):
    def test_parse_datetime_from_filename_formats(self) -> None:
        cases = [
            ("smartRow-20261214-1939.fit", "2026-12-14T19:39:00+00:00"),
            ("garmin-20261214-1939.fit", "2026-12-14T19:39:00+00:00"),
            ("smartRow-202612141939.fit", "2026-12-14T19:39:00+00:00"),
            ("garmin-202612142013.fit", "2026-12-14T20:13:00+00:00"),
            ("WaterRower_2026-12-14_19-39.fit", "2026-12-14T19:39:00+00:00"),
        ]
        for fname, expected in cases:
            ts = cr._parse_datetime_from_filename(Path(fname))
            self.assertIsNotNone(ts, f"Failed to parse {fname}")
            self.assertEqual(ts.isoformat(), expected)

    @staticmethod
    def _write_synthetic_pair(
        folder: Path,
        sr_name: str,
        gm_name: str,
        start_iso: str,
        n_strokes: int,
        base_spm: float,
        base_power: float,
        gm_power_scale: float,
        gm_start_delay_s: int = 4,
    ) -> None:
        times = pd.date_range(start_iso, periods=n_strokes, freq="2s")
        spm = base_spm + 2.0 * np.sin(np.linspace(0, 4 * np.pi, len(times)))
        power = base_power + 12.0 * np.sin(np.linspace(0, 4 * np.pi, len(times)))
        speed = (power / 2.80) ** (1.0 / 3.0)
        dist = np.cumsum(speed * 2.0)
        sr_df_in = pd.DataFrame({
            "Timestamp (UTC)": [t.isoformat() for t in times],
            "Stroke rate (SPM)": np.round(spm, 1),
            "Stroke (#)": np.arange(1, len(times) + 1),
            "Actual power (W)": np.round(power, 1),
            "Actual split (s)": np.round(500.0 * ((2.80 / power) ** (1.0 / 3.0)), 2),
            "Distance (m)": np.round(dist, 1),
            "Work (J)": np.round(power * 60.0 / spm, 1),
        })
        sr_df_in.to_csv(folder / sr_name, sep=";", decimal=",", index=False)

        gm_start = times[0] + pd.Timedelta(seconds=gm_start_delay_s)
        gm_times = pd.date_range(gm_start, periods=n_strokes * 2 - 4, freq="1s")
        t_gm = (gm_times - times[0]).total_seconds().to_numpy()
        t_sr = (times - times[0]).total_seconds().to_numpy()
        gm_spm = np.interp(t_gm, t_sr, spm)
        gm_power = np.interp(t_gm, t_sr, power) * gm_power_scale
        gm_speed = (gm_power / 2.80) ** (1.0 / 3.0)
        gm_dist = np.cumsum(gm_speed)
        gm_df_in = pd.DataFrame({
            "timestamp": [t.isoformat() for t in gm_times],
            "x_stroke_rate_0_9": np.round(gm_spm, 1),
            "x_stroke_count_0_12": np.round(np.interp(t_gm, t_sr, np.arange(1, len(times) + 1)), 0),
            "x_power_0_8": np.round(gm_power, 1),
            "x_instant_pace_0_10": np.round(500.0 * ((2.80 / gm_power) ** (1.0 / 3.0)), 1),
            "x_distance_0_11": np.round(gm_dist, 1),
        })
        gm_df_in.to_csv(folder / gm_name, sep=",", decimal=".", index=False)

    def test_discover_and_run_multi_pair_chronological_and_global_opt(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            # Create pair 2 first (later timestamp) and pair 1 second to verify chronological sorting
            self._write_synthetic_pair(
                tmp,
                "smartRow-20261214-2013.csv",
                "garmin-20261214-2013.csv",
                "2026-12-14T19:13:00Z",
                n_strokes=70,
                base_spm=26.0,
                base_power=145.0,
                gm_power_scale=1.18,
                gm_start_delay_s=6,
            )
            self._write_synthetic_pair(
                tmp,
                "smartRow-20261214-1939.csv",
                "garmin-20261214-1939.csv",
                "2026-12-14T18:39:00Z",
                n_strokes=50,
                base_spm=22.0,
                base_power=110.0,
                gm_power_scale=1.22,
                gm_start_delay_s=4,
            )
            # Unmatched reference + unmatched garmin + ignored file
            self._write_synthetic_pair(
                tmp,
                "smartRow-20261215-0800.csv",
                "garmin-20261215-0930.csv",
                "2026-12-15T08:00:00Z",
                n_strokes=30,
                base_spm=24.0,
                base_power=120.0,
                gm_power_scale=1.0,
                gm_start_delay_s=5400,  # 90 min apart -> outside 15 min tolerance
            )
            (tmp / "readme.txt").write_text("ignored", encoding="utf-8")

            disc = cr.discover_session_pairs(tmp, tolerance_min=15.0)
            self.assertEqual(len(disc["pairs"]), 2)
            # Strictly chronological order
            self.assertEqual(disc["pairs"][0]["sr_path"].name, "smartRow-20261214-1939.csv")
            self.assertEqual(disc["pairs"][0]["gm_path"].name, "garmin-20261214-1939.csv")
            self.assertEqual(disc["pairs"][1]["sr_path"].name, "smartRow-20261214-2013.csv")
            self.assertEqual(disc["pairs"][1]["gm_path"].name, "garmin-20261214-2013.csv")
            self.assertEqual(len(disc["unmatched_reference"]), 1)
            self.assertEqual(len(disc["unmatched_garmin"]), 1)
            self.assertEqual(len(disc["ignored_files"]), 1)

            # End-to-end CLI in multi-pair mode with JSON output
            out_json = tmp / "multi_result.json"
            rc = cr.main(["--data-dir", str(tmp), "--json-out", str(out_json)])
            self.assertEqual(rc, 0)
            payload = json.loads(out_json.read_text(encoding="utf-8"))
            self.assertEqual(payload["mode"], "multi_pair")
            self.assertEqual(payload["discovery"]["pair_count"], 2)
            self.assertEqual(len(payload["sessions"]), 2)
            gsim = payload["global_simulation"]
            self.assertEqual(gsim["status"], "ok")
            self.assertEqual(gsim["session_count"], 2)
            self.assertEqual(gsim["weighting"], "active_duration_s")
            cal = gsim["calibration"]
            self.assertLessEqual(cal["optimizer_loss"], cal["current_mc_loss"])
            self.assertIn("POWER_CALIBRATION_FACTOR", cal["recommended_constants"])


class TestHeartRateSupport(unittest.TestCase):
    def test_resolve_hr_profile_auto_and_overrides(self) -> None:
        df = pd.DataFrame({"gm_heart_rate_bpm": [110.0, 145.0, 172.0]})
        meta = {"fit_session": {"resting_heart_rate": 61.0, "max_heart_rate": 172.0}}
        prof = cr.resolve_hr_profile([meta], [df])
        self.assertEqual(prof["hr_rest_bpm"], 61.0)
        self.assertEqual(prof["hr_rest_source"], "fit_user_profile")
        self.assertEqual(prof["hr_max_bpm"], 190.0)
        self.assertEqual(prof["hr_max_source"], "default")

        # Observed max > 190 bumps hr_max automatically
        df_hi = pd.DataFrame({"gm_heart_rate_bpm": [120.0, 196.0]})
        prof_hi = cr.resolve_hr_profile([], [df_hi])
        self.assertEqual(prof_hi["hr_rest_bpm"], 60.0)
        self.assertEqual(prof_hi["hr_max_bpm"], 196.0)
        self.assertEqual(prof_hi["hr_max_source"], "observed_max")

        # Explicit CLI overrides win
        prof_ov = cr.resolve_hr_profile([meta], [df], hr_rest_override=52.0, hr_max_override=182.0)
        self.assertEqual(prof_ov["hr_rest_bpm"], 52.0)
        self.assertEqual(prof_ov["hr_rest_source"], "cli_override")
        self.assertEqual(prof_ov["hr_max_bpm"], 182.0)
        self.assertEqual(prof_ov["hr_max_source"], "cli_override")

    def test_hr_modulation_guardrails_and_fallback(self) -> None:
        n = 120
        hr = np.full(n, 165.0, dtype=float)
        hr[70:75] = 0.0      # dropout
        hr[80:85] = np.nan   # missing
        hr[90:92] = 250.0    # out of physiological range
        aligned = pd.DataFrame({"gm_heart_rate_bpm": hr})
        active = np.ones(n, dtype=bool)
        prof = {"hr_rest_bpm": 60.0, "hr_max_bpm": 190.0}

        fac = cr._compute_hr_modulation_factor(
            aligned, active, prof, hr_ref_hrr=0.50, hr_k=0.80, drift_k=0.0
        )
        # Warmup ramp starts near 1.0 at t=0 and grows by t=60
        self.assertAlmostEqual(fac[0], 1.0, delta=0.02)
        self.assertGreater(fac[60], fac[5])
        # Bounded within [0.80, 1.20]
        self.assertTrue(np.all((fac >= 0.80) & (fac <= 1.20)))
        # Dropouts / invalid HR fall back cleanly to 1.0
        self.assertTrue(np.all(fac[70:75] == 1.0))
        self.assertTrue(np.all(fac[80:85] == 1.0))
        self.assertTrue(np.all(fac[90:92] == 1.0))

        # Absent HR column -> all 1.0
        fac_none = cr._compute_hr_modulation_factor(
            pd.DataFrame({"gm_spm": np.full(n, 24.0)}), active, prof, hr_ref_hrr=0.50, hr_k=0.40, drift_k=0.0
        )
        self.assertTrue(np.all(fac_none == 1.0))

    def test_hr_diagnostics_and_mixed_multi_session_ab_candidate(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            # Session 1: with HR strongly correlated with power (effort varies at constant SPM)
            n1 = 180
            t1 = pd.date_range("2026-12-15T08:00:00Z", periods=n1, freq="1s")
            spm1 = np.full(n1, 24.0)
            effort1 = np.linspace(0.85, 1.18, n1)
            power1 = 120.0 * effort1
            speed1 = (power1 / 2.80) ** (1.0 / 3.0)
            hr1 = 115.0 + 45.0 * (effort1 - 0.85) / (1.18 - 0.85)
            pd.DataFrame({
                "Timestamp (UTC)": [t.isoformat() for t in t1],
                "Stroke rate (SPM)": spm1,
                "Stroke (#)": np.cumsum(spm1 / 60.0),
                "Actual power (W)": np.round(power1, 1),
                "Actual split (s)": np.round(500.0 / speed1, 2),
                "Distance (m)": np.round(np.cumsum(speed1), 1),
                "Heart rate (bpm)": np.round(hr1 + 1.0, 1),
            }).to_csv(tmp / "smartRow-20261215-0800.csv", sep=";", decimal=",", index=False)
            gm_p1 = np.full(n1, 120.0)
            gm_s1 = (gm_p1 / 2.80) ** (1.0 / 3.0)
            pd.DataFrame({
                "timestamp": [t.isoformat() for t in t1],
                "x_stroke_rate_0_9": spm1,
                "x_stroke_count_0_12": np.round(np.cumsum(spm1 / 60.0), 0),
                "x_power_0_8": gm_p1,
                "x_instant_pace_0_10": np.round(500.0 / gm_s1, 1),
                "x_distance_0_11": np.round(np.cumsum(gm_s1), 1),
                "heart_rate": np.round(hr1, 0),
            }).to_csv(tmp / "garmin-20261215-0800.csv", sep=",", decimal=".", index=False)

            # Session 2: WITHOUT HR column (verifies mixed-session fallback)
            TestMultiPairDiscoveryAndAggregation._write_synthetic_pair(
                tmp,
                "smartRow-20261215-0900.csv",
                "garmin-20261215-0900.csv",
                "2026-12-15T09:00:00Z",
                n_strokes=60,
                base_spm=24.0,
                base_power=120.0,
                gm_power_scale=1.05,
                gm_start_delay_s=2,
            )

            out_json = tmp / "hr_multi.json"
            rc = cr.main(["--data-dir", str(tmp), "--hr-rest", "58", "--hr-max", "188", "--json-out", str(out_json)])
            self.assertEqual(rc, 0)
            payload = json.loads(out_json.read_text(encoding="utf-8"))

            s1_diag = payload["sessions"][0]["simulations"]["hr_diagnostics"]
            s2_diag = payload["sessions"][1]["simulations"]["hr_diagnostics"]
            self.assertTrue(s1_diag["present"])
            self.assertGreater(s1_diag["r_hr_vs_sr_power"], 0.90)
            self.assertIsNotNone(s1_diag["sr_vs_gm_hr"])
            self.assertFalse(s2_diag["present"])

            gsim = payload["global_simulation"]
            self.assertEqual(gsim["hr_sessions_count"], 1)
            self.assertEqual(gsim["hr_profile"]["hr_rest_bpm"], 58.0)
            self.assertEqual(gsim["hr_profile"]["hr_max_bpm"], 188.0)
            variant_names = [v["name"] for v in gsim["variants"]]
            hr_variants = [v for v in gsim["variants"] if "Cardio" in v["name"]]
            self.assertEqual(len(hr_variants), 1, f"Expected global HR A/B variant in {variant_names}")
            # HR A/B candidate improves or matches global optimized loss without altering --apply constants
            self.assertLessEqual(hr_variants[0]["loss"]["total_loss"], gsim["calibration"]["optimizer_loss"] + 1e-3)
            self.assertNotIn("AB_HR_HRR_K", gsim["calibration"]["recommended_constants"])


class TestImpulseAbsoluteAndHorizontalSigned(unittest.TestCase):
    def test_simulate_variant_impulse_absolute_distinguishes_effort_at_same_spm(self) -> None:
        n = 60
        aligned = pd.DataFrame({
            "gm_spm": np.full(n, 26.0),
            "gm_power_w": np.full(n, 110.0),
            "sr_power_w": np.full(n, 110.0),
            "sr_pace_s": np.full(n, 145.0),
            "sr_distance_m_tared": np.cumsum(np.full(n, 3.4)),
            "sr_stroke_length_cm": np.full(n, 105.0),
        })
        aeff_dummy = np.full(n, 5.60)
        soft = cr._simulate_variant(
            aligned,
            aeff_dummy,
            name="soft",
            power_cal_factor=0.556,
            ref_boat_speed=3.93,
            spm_exp=0.45,
            accel_exp=0.0,
            aeff_norm_mode="impulse_absolute",
            impulse_series=np.full(n, 4.76),
            impulse_ref=5.65,
            impulse_exp=0.35,
            handle_base_m=1.05,
            handle_impulse_slope=0.14,
        )
        hard = cr._simulate_variant(
            aligned,
            aeff_dummy,
            name="hard",
            power_cal_factor=0.556,
            ref_boat_speed=3.93,
            spm_exp=0.45,
            accel_exp=0.0,
            aeff_norm_mode="impulse_absolute",
            impulse_series=np.full(n, 6.12),
            impulse_ref=5.65,
            impulse_exp=0.35,
            handle_base_m=1.05,
            handle_impulse_slope=0.14,
        )
        soft_power = soft["metrics"]["power_w"]["gm_mean"]
        hard_power = hard["metrics"]["power_w"]["gm_mean"]
        soft_len = soft["metrics"]["stroke_length_cm"]["gm_mean"]
        hard_len = hard["metrics"]["stroke_length_cm"]["gm_mean"]
        self.assertGreater(hard_power, soft_power + 25.0)
        self.assertGreater(hard_len, soft_len + 12.0)

    def test_replay_horizontal_signed_separates_drive_from_braking(self) -> None:
        rate = 25.0
        duration_s = 20.0
        n = int(duration_s * rate)
        t = np.arange(n) / rate
        x = np.zeros(n, dtype=float)
        y = np.zeros(n, dtype=float)
        z = np.full(n, 1000.0, dtype=float)

        for k in range(8):
            t_start = 0.5 + k * 2.3
            drive_mask = (t >= t_start) & (t < t_start + 0.65)
            brake_mask = (t >= t_start + 0.65) & (t < t_start + 1.15)
            if drive_mask.any():
                phase_d = (t[drive_mask] - t_start) / 0.65
                x[drive_mask] = 700.0 * np.sin(np.pi * phase_d)
                z[drive_mask] += 300.0 * np.sin(np.pi * phase_d)
            if brake_mask.any():
                phase_b = (t[brake_mask] - (t_start + 0.65)) / 0.50
                x[brake_mask] = -650.0 * np.sin(np.pi * phase_b)
                z[brake_mask] += 300.0 * np.sin(np.pi * phase_b)

        accel_df = pd.DataFrame({"t_s": t, "x_mg": x, "y_mg": y, "z_mg": z})
        res = cr.replay_wrist_estimator_25hz(accel_df, mode="horizontal_signed")
        self.assertEqual(res["status"], "ok")
        self.assertGreaterEqual(res["strokes_detected"], 6)
        self.assertGreaterEqual(res["mean_drive_ms"], 450.0)
        self.assertLessEqual(res["mean_drive_ms"], 850.0)
        self.assertGreater(res["mean_impulse"], 0.0)

        res_legacy = cr.replay_wrist_estimator_25hz(accel_df, mode="legacy")
        self.assertEqual(res_legacy["status"], "ok")
        self.assertIn("mean_impulse", res_legacy)
        self.assertGreater(res_legacy["mean_impulse"], 0.0)

    def test_ab_impulse_absolute_variant_and_defaults(self) -> None:
        for key in ("CAL_REF_IMPULSE_MS", "CAL_IMPULSE_EXP", "HANDLE_LEN_IMPULSE_SLOPE"):
            self.assertIn(key, cr.DEFAULT_ALGO)

        n = 120
        ts = pd.date_range("2026-12-16T10:00:00Z", periods=n, freq="1s")
        # Constant SPM=24 while effort (impulse) varies strongly between halves
        spm = np.full(n, 24.0)
        imp = np.concatenate([np.full(n // 2, 4.70), np.full(n - n // 2, 6.40)])
        v_true = 3.93 * ((imp / 5.65) ** 0.35)
        sr_power = np.round(2.80 * (v_true ** 3) * 0.556)
        sr_pace = np.round(500.0 * ((2.80 / sr_power) ** (1.0 / 3.0)))
        sr_speed = (sr_power / 2.80) ** (1.0 / 3.0)
        sr_len_cm = np.round((1.05 + (imp - 5.65) * 0.14) * 100.0)

        aligned = pd.DataFrame(
            {
                "sr_spm": spm,
                "sr_power_w": sr_power,
                "sr_pace_s": sr_pace,
                "sr_distance_m_tared": np.cumsum(sr_speed) - sr_speed[0],
                "sr_stroke_length_cm": sr_len_cm,
                "gm_spm": spm,
                "gm_wrist_spm": spm,
                "gm_power_w": np.full(n, 100.0),
                "gm_pace_s": np.full(n, 152.0),
                "gm_distance_m_tared": np.cumsum(np.full(n, 3.3)) - 3.3,
                "gm_wrist_aeff": np.full(n, 5.60),
                "gm_wrist_drive_impulse": imp,
            },
            index=ts,
        )
        sim = cr.simulate_wrist_improvements(aligned)
        self.assertEqual(sim["status"], "ok")
        v8 = [v for v in sim["variants"] if v["name"].startswith("8. Candidat A/B Impulse absolu")]
        self.assertEqual(len(v8), 1)
        self.assertLess(v8[0]["loss"]["total_loss"], sim["variants"][0]["loss"]["total_loss"])
        self.assertIn("CAL_IMPULSE_EXP", v8[0]["params"])
        self.assertIn("HANDLE_LEN_IMPULSE_SLOPE", v8[0]["params"])

        session_entry = {
            "sr_path": Path("smartRow-20261216-1000.csv"),
            "gm_path": Path("garmin-20261216-1000.fit"),
            "gm_meta": None,
            "start_utc": ts[0].isoformat(),
            "applied_lag_s": 0,
            "aligned": aligned,
            "sim": sim,
        }
        gsim = cr.simulate_wrist_improvements_multi([session_entry])
        self.assertEqual(gsim["status"], "ok")
        gv8 = [v for v in gsim["variants"] if v["name"].startswith("8. Candidat A/B Impulse absolu")]
        self.assertEqual(len(gv8), 1)
        self.assertLess(gv8[0]["loss"]["total_loss"], gsim["variants"][0]["loss"]["total_loss"])
        for k in (
            "POWER_CALIBRATION_FACTOR",
            "CAL_REF_BOAT_SPEED_MS",
            "CAL_SPM_EXP",
            "CAL_REF_IMPULSE_MS",
            "CAL_IMPULSE_EXP",
            "HANDLE_LEN_BASE_M",
            "HANDLE_LEN_IMPULSE_SLOPE",
        ):
            self.assertIn(k, gv8[0]["params"])


class TestZuptStrokeLengthAndAntiShake(unittest.TestCase):
    def test_load_estimator_constants_parses_zupt_constants(self) -> None:
        algo, meta = cr.load_estimator_constants(ESTIMATOR_MC)
        self.assertEqual(meta["status"], "parsed_from_mc")
        for key in (
            "ZUPT_MIN_STROKE_LEN_M",
            "ZUPT_MIN_PULL_VEL_MS",
            "ZUPT_MIN_LIN_ACCEL_FRAC",
            "ZUPT_MIN_LIN_RATIO",
            "ZUPT_LEN_TO_HANDLE_RATIO",
            "CAL_REF_STROKE_LEN_M",
            "CAL_STROKE_LEN_EXP",
            "CAL_REF_VPULL_MS",
            "CAL_VPULL_EXP",
        ):
            self.assertIn(key, meta["parsed_keys"])
            self.assertGreater(algo[key], 0.0)

    def test_estimate_dynamic_power_from_zupt_gates_and_monotonicity(self) -> None:
        algo, _ = cr.load_estimator_constants(ESTIMATOR_MC)
        self.assertEqual(cr.estimate_dynamic_power_from_zupt(8.0, 1.55, 2.20, algo), 0.0)
        self.assertEqual(cr.estimate_dynamic_power_from_zupt(26.0, 0.30, 2.20, algo), 0.0)
        self.assertEqual(cr.estimate_dynamic_power_from_zupt(26.0, 1.55, 0.40, algo), 0.0)

        w_short = cr.estimate_dynamic_power_from_zupt(26.0, 1.15, 2.00, algo)
        w_ref = cr.estimate_dynamic_power_from_zupt(26.0, 1.55, 2.20, algo)
        w_long = cr.estimate_dynamic_power_from_zupt(26.0, 1.85, 2.90, algo)
        w_cap = cr.estimate_dynamic_power_from_zupt(44.0, 2.40, 4.00, algo)
        self.assertGreater(w_ref, w_short + 25.0)
        self.assertGreater(w_long, w_ref + 30.0)
        self.assertLessEqual(w_cap, algo["MAX_WATTS"])

    def _make_rowing_trace(self, period_s: float, drive_s: float, stroke_len_m: float, cycles: int = 8) -> pd.DataFrame:
        rate = 25.0
        dt = 1.0 / rate
        v_peak = stroke_len_m * np.pi / (2.0 * drive_s)
        v_rec = stroke_len_m * np.pi / (2.0 * (period_s - drive_s))
        xs = [0.0] * 12
        ys = [0.0] * 12
        zs = [1000.0] * 12

        def _spd(u: float) -> float:
            if u < drive_s:
                return float(v_peak * np.sin(np.pi * u / drive_s))
            return float(-v_rec * np.sin(np.pi * (u - drive_s) / (period_s - drive_s)))

        n_cyc = int(period_s * rate + 0.5)
        for _ in range(cycles):
            v0 = _spd(0.0)
            for i in range(n_cyc):
                v1 = _spd((i + 1) * dt)
                xs.append(((v1 - v0) / dt) / 0.00980665)
                ys.append(0.0)
                zs.append(1000.0)
                v0 = v1
        t = np.arange(len(xs), dtype=float) / rate
        return pd.DataFrame({"t_s": t, "x_mg": xs, "y_mg": ys, "z_mg": zs})

    def test_replay_zupt_cycle_rejects_shakes_and_twists_accepts_real_rowing(self) -> None:
        algo, _ = cr.load_estimator_constants(ESTIMATOR_MC)
        rate = 25.0
        n = 500
        t = np.arange(n, dtype=float) / rate

        # 1. Fast 2 Hz wrist flick (+/-12 cm) -> REJECTED
        ax_flick = -0.12 * ((2 * np.pi * 2.0) ** 2) * np.sin(2 * np.pi * 2.0 * t)
        df_flick = pd.DataFrame({"t_s": t, "x_mg": ax_flick / 0.00980665, "y_mg": np.zeros(n), "z_mg": np.full(n, 1000.0)})
        r_flick = cr.replay_wrist_estimator_25hz(df_flick, algo=algo, mode="zupt_cycle")
        self.assertEqual(r_flick["strokes_detected"], 0)
        self.assertEqual(r_flick["mean_power_w"], 0.0)

        # 2. Short 25 cm arm pump at 26 SPM -> REJECTED
        df_pump = self._make_rowing_trace(60.0 / 26.0, 0.70, 0.25, cycles=10)
        r_pump = cr.replay_wrist_estimator_25hz(df_pump, algo=algo, mode="zupt_cycle")
        self.assertEqual(r_pump["strokes_detected"], 0)
        self.assertEqual(r_pump["mean_power_w"], 0.0)

        # 3. Pure & noisy +/-45 deg wrist twist at 26 SPM -> REJECTED
        period = 60.0 / 26.0
        phase = t % period
        theta = np.where(phase < 0.75, np.radians(45.0) * np.sin(np.pi * phase / 0.75), 0.0)
        rng = np.random.default_rng(7)
        df_twist = pd.DataFrame({
            "t_s": t,
            "x_mg": 1000.0 * np.sin(theta) + rng.normal(0.0, 14.0, n),
            "y_mg": rng.normal(0.0, 14.0, n),
            "z_mg": 1000.0 * np.cos(theta) + rng.normal(0.0, 14.0, n),
        })
        r_twist = cr.replay_wrist_estimator_25hz(df_twist, algo=algo, mode="zupt_cycle")
        self.assertEqual(r_twist["strokes_detected"], 0)
        self.assertEqual(r_twist["mean_power_w"], 0.0)

        # 4. Real rowing at identical 26 SPM: longer stroke length yields higher power & handle_len_cm
        df_short = self._make_rowing_trace(period, 0.76, 1.05, cycles=8)
        df_long = self._make_rowing_trace(period, 0.76, 1.75, cycles=8)
        r_short = cr.replay_wrist_estimator_25hz(df_short, algo=algo, mode="zupt_cycle")
        r_long = cr.replay_wrist_estimator_25hz(df_long, algo=algo, mode="zupt_cycle")
        self.assertGreaterEqual(r_short["strokes_detected"], 6)
        self.assertGreaterEqual(r_long["strokes_detected"], 6)
        self.assertGreater(r_long["mean_power_w"], r_short["mean_power_w"] + 40.0)
        self.assertGreater(r_long["mean_handle_len_cm"], r_short["mean_handle_len_cm"] + 30.0)


if __name__ == "__main__":
    unittest.main()
