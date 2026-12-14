#!/usr/bin/env python3
"""Tests unitaires et d'intégration pour compare_rowing.py (FIT & CSV)."""

from __future__ import annotations

import json
import shutil
import tempfile
import unittest
from pathlib import Path

import numpy as np
import pandas as pd

import compare_rowing as cr

DATA_DIR = Path(__file__).parent / "data"
SMARTROW_FIT = DATA_DIR / "smartRow.fit"
GARMIN_FIT = DATA_DIR / "garmin.fit"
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

        with self.assertRaises(ValueError):
            cr.estimate_optimal_lag(sr_df, gm_df, align_mode="utc")

        sync = cr.estimate_optimal_lag(sr_df, gm_df, align_mode="auto")
        self.assertEqual(sync["align_mode_used"], "relative")
        self.assertEqual(sync["utc_overlap_s"], 0.0)
        # Corrélation faible -> lag automatique rejeté (recommandé = 0 s)
        self.assertTrue(sync["lag_rejected_low_corr"])
        self.assertEqual(sync["recommended_lag_s"], 0)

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
            self.assertEqual(payload["sync_info"]["align_mode_used"], "relative")
            self.assertEqual(payload["applied_lag_s"], 0)
            self.assertEqual(payload["metrics"]["global"]["power_w"]["status"], "ok")
            self.assertEqual(payload["metrics"]["global"]["distance_m"]["status"], "ok")
            self.assertEqual(payload["metrics"]["global"]["peak_force_n"]["status"], "absent")
            self.assertEqual(payload["simulations"]["status"], "ok")
            self.assertEqual(len(payload["simulations"]["variants"]), 6)
            cal = payload["simulations"]["calibration"]
            self.assertLess(cal["optimizer_loss"], cal["raw_garmin_loss"])
            self.assertLess(cal["optimizer_loss"], cal["current_mc_loss"])
            for k in (
                "POWER_CALIBRATION_FACTOR",
                "CAL_REF_BOAT_SPEED_MS",
                "CAL_SPM_EXP",
                "CAL_ACCEL_EXP",
                "AEFF_SESSION_BASE_ALPHA",
            ):
                self.assertIn(k, cal["recommended_constants"])


if __name__ == "__main__":
    unittest.main()
