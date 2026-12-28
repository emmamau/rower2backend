#!/usr/bin/env python3
"""
compare_rowing.py — Recalibration de l'estimation FTMS Garmin autonome (mode sans rameur)
à partir de la vérité terrain SmartRow (.fit / .csv) pour les courses rowerrace.com.

Principe :
  - smartRow.fit / smartrow.csv = données de référence (vérité terrain).
  - garmin.fit / garmin.csv     = données FTMS estimées par la montre en mode autonome
                                  (sans rameur connecté), à ajuster.
  - Les constantes actuelles sont lues automatiquement depuis garmin/source/WristRowerEstimator.mc
    et optimisées pour aligner puissance, allure (/500m) et distance finale sur SmartRow.

Usage:
    python compare_rowing.py --smartrow data/smartRow.fit --garmin data/garmin.fit
    python compare_rowing.py --smartrow data/smartRow.fit --garmin data/garmin.fit --apply
    python compare_rowing.py --smartrow data/smartrow.csv --garmin data/garmin.csv --json-out results.json
"""

from __future__ import annotations

import argparse
import json
import math
import os
import re
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
import pandas as pd
from scipy.optimize import minimize
from scipy.stats import pearsonr

try:
    from fitparse import FitFile  # type: ignore
except ImportError:
    FitFile = None


# =============================================================================
# Constantes de WristRowerEstimator.mc (repli par défaut + lecture dynamique .mc)
# =============================================================================
DEFAULT_ESTIMATOR_MC = Path(__file__).resolve().parent / "garmin" / "source" / "WristRowerEstimator.mc"

DEFAULT_ALGO: Dict[str, float] = {
    "POWER_CALIBRATION_FACTOR": 0.556,
    "CAL_REF_BOAT_SPEED_MS": 3.93,
    "CAL_REF_SPM": 24.0,
    "CAL_REF_ACCEL_MS2": 5.60,
    "CAL_SPM_EXP": 0.45,
    "CAL_ACCEL_EXP": 0.06,
    "DRIVE_MEAN_ACCEL_WEIGHT": 0.55,
    "ERG_DRAG_CONST": 2.80,
    "MIN_SPM": 10.0,
    "MAX_SPM": 36.0,
    "MAX_WATTS": 250.0,
    "MIN_DRIVE_ACCEL_MS2": 1.50,
    "MAX_DRIVE_ACCEL_MS2": 18.00,
    "AEFF_SESSION_BASE_ALPHA": 0.02,
    "AEFF_SESSION_BASE_MIN": 2.00,
    "AEFF_RATIO_MIN": 0.80,
    "AEFF_RATIO_MAX": 1.25,
    "HANDLE_LEN_BASE_M": 1.05,
    "HANDLE_LEN_REF_AEFF": 5.60,
    "HANDLE_LEN_SLOPE": 0.008,
    "CAL_REF_IMPULSE_MS": 5.65,
    "CAL_IMPULSE_EXP": 0.00,
    "IMPULSE_RATIO_MIN": 0.50,
    "IMPULSE_RATIO_MAX": 1.50,
    "HANDLE_LEN_IMPULSE_SLOPE": 0.000,
    "MIN_HANDLE_LENGTH_M": 0.55,
    "MAX_HANDLE_LENGTH_M": 1.25,
    "FORCE_FORM_FACTOR": 0.618,
    "FORCE_CALIBRATION_GAIN": 1.00,
    "ZUPT_MIN_STROKE_LEN_M": 0.45,
    "ZUPT_MIN_PULL_VEL_MS": 0.65,
    "ZUPT_MIN_LIN_ACCEL_FRAC": 0.10,
    "ZUPT_MIN_LIN_RATIO": 0.60,
    "ZUPT_LEN_TO_HANDLE_RATIO": 1.38,
    "CAL_REF_STROKE_LEN_M": 1.55,
    "CAL_STROKE_LEN_EXP": 0.355,
    "STROKE_LEN_RATIO_MIN": 0.65,
    "STROKE_LEN_RATIO_MAX": 1.55,
    "CAL_REF_VPULL_MS": 2.20,
    "CAL_VPULL_EXP": 0.095,
    "VPULL_RATIO_MIN": 0.65,
    "VPULL_RATIO_MAX": 1.70,
}

# Alias rétro-compatible pour les appelants externes / tests
CURRENT_ALGO: Dict[str, float] = dict(DEFAULT_ALGO)

_MC_CONST_RE = re.compile(
    r"^[ \t]*(?:public|private)[ \t]+static[ \t]+const[ \t]+([A-Z0-9_]+)[ \t]*=[ \t]*([-+]?\d+(?:\.\d+)?)f?[ \t]*;"
)


def load_estimator_constants(mc_path: Optional[Path] = None) -> Tuple[Dict[str, float], Dict[str, Any]]:
    """
    Lit les constantes numériques directement depuis garmin/source/WristRowerEstimator.mc.
    Complète avec DEFAULT_ALGO si le fichier est absent ou si une constante manque.
    """
    algo = dict(DEFAULT_ALGO)
    resolved = mc_path if mc_path is not None else DEFAULT_ESTIMATOR_MC
    parsed_keys: List[str] = []
    source_status = "default_fallback"

    if resolved.exists():
        text = resolved.read_text(encoding="utf-8", errors="replace")
        for line in text.splitlines():
            m = _MC_CONST_RE.match(line)
            if not m:
                continue
            key, val_str = m.group(1), m.group(2)
            if key in algo:
                algo[key] = float(val_str)
                parsed_keys.append(key)
        source_status = "parsed_from_mc"

    meta = {
        "path": str(resolved),
        "status": source_status,
        "parsed_count": len(parsed_keys),
        "parsed_keys": sorted(parsed_keys),
        "constants": dict(algo),
    }
    return algo, meta


def apply_calibration_to_mc(
    mc_path: Path,
    updates: Dict[str, float],
) -> Dict[str, Tuple[float, float]]:
    """
    Met à jour les constantes calibrées dans WristRowerEstimator.mc en préservant
    strictement la mise en forme Monkey C (suffixe 'f', indentation et commentaires).
    Retourne {const_name: (old_val, new_val)} pour les constantes modifiées.
    """
    if not mc_path.exists():
        raise FileNotFoundError(f"Fichier introuvable : {mc_path}")

    decimals_map = {
        "POWER_CALIBRATION_FACTOR": 3,
        "CAL_REF_BOAT_SPEED_MS": 3,
        "CAL_SPM_EXP": 3,
        "CAL_ACCEL_EXP": 3,
        "DRIVE_MEAN_ACCEL_WEIGHT": 3,
        "AEFF_SESSION_BASE_ALPHA": 4,
        "HANDLE_LEN_BASE_M": 2,
        "HANDLE_LEN_SLOPE": 3,
        "CAL_REF_IMPULSE_MS": 2,
        "CAL_IMPULSE_EXP": 3,
        "HANDLE_LEN_IMPULSE_SLOPE": 3,
        "FORCE_FORM_FACTOR": 3,
        "CAL_REF_STROKE_LEN_M": 2,
        "CAL_STROKE_LEN_EXP": 3,
        "CAL_REF_VPULL_MS": 2,
        "CAL_VPULL_EXP": 3,
        "ZUPT_LEN_TO_HANDLE_RATIO": 2,
    }

    lines = mc_path.read_text(encoding="utf-8").splitlines(keepends=True)
    changed: Dict[str, Tuple[float, float]] = {}

    for i, line in enumerate(lines):
        for key, new_val in updates.items():
            pat = re.compile(
                rf"^([ \t]*(?:public|private)[ \t]+static[ \t]+const[ \t]+{re.escape(key)}[ \t]*=[ \t]*)"
                rf"([-+]?\d+(?:\.\d+)?)(f?)([ \t]*;.*\r?\n?)$"
            )
            m = pat.match(line)
            if m:
                old_val = float(m.group(2))
                dec = decimals_map.get(key, 3)
                formatted = f"{new_val:.{dec}f}"
                suffix = m.group(3) or "f"
                lines[i] = f"{m.group(1)}{formatted}{suffix}{m.group(4)}"
                changed[key] = (old_val, float(formatted))
                break

    mc_path.write_text("".join(lines), encoding="utf-8")
    return changed

CANONICAL_METRICS = [
    ("spm", "Cadence", "SPM", False),
    ("stroke_count", "Coups (cumul recalé)", "coups", True),
    ("power_w", "Puissance", "W", False),
    ("pace_s", "Allure (/500m)", "s", False),
    ("distance_m", "Distance (cumul recalé)", "m", True),
    ("peak_force_n", "Force max", "N", False),
    ("stroke_work_j", "Travail / coup", "J", False),
    ("stroke_length_cm", "Longueur tirage", "cm", False),
    ("stroke_quality_pct", "Qualité du coup", "%", False),
]


# =============================================================================
# Étape 1 : Chargement et harmonisation des données
# =============================================================================
def _detect_csv_format(path: Path) -> Tuple[str, str]:
    """Détecte séparateur de colonnes et séparateur décimal d'un CSV."""
    with path.open("r", encoding="utf-8-sig", errors="replace") as f:
        header = f.readline()
        sample = f.readline()
    sep = ";" if header.count(";") >= header.count(",") else ","
    decimal = "," if sep == ";" and "," in sample else "."
    return sep, decimal


def _to_numeric(series: pd.Series) -> pd.Series:
    if pd.api.types.is_numeric_dtype(series):
        return series.astype(float)
    cleaned = series.astype(str).str.strip().str.replace(",", ".", regex=False)
    return pd.to_numeric(cleaned, errors="coerce")


def _find_col(df: pd.DataFrame, candidates: List[str]) -> Optional[str]:
    lower_map = {c.strip().lower(): c for c in df.columns}
    for cand in candidates:
        if cand.lower() in lower_map:
            return lower_map[cand.lower()]
    return None


def _load_fit_records(
    path: Path,
    *,
    prefer_dev_fields: bool = False,
) -> Tuple[pd.DataFrame, Dict[str, Any]]:
    """
    Lit les messages 'record' et un résumé du message 'session' d'un fichier .fit.
    Gère explicitement les collisions entre champs natifs FIT (Field) et champs
    développeur Connect IQ (DevField), ex. 'distance' natif (=0.0) vs DevField.
    """
    if FitFile is None:
        raise RuntimeError("Le paquet 'fitparse' est requis pour lire un fichier .fit.")
    fitfile = FitFile(str(path))
    rows: List[Dict[str, Any]] = []
    for record in fitfile.get_messages("record"):
        native_fields: Dict[str, Any] = {}
        dev_fields: Dict[str, Any] = {}
        for field in record:
            if field.value is None:
                continue
            if type(field.field).__name__ == "DevField":
                dev_fields[field.name] = field.value
            else:
                native_fields[field.name] = field.value
        row = {**native_fields, **dev_fields} if prefer_dev_fields else {**dev_fields, **native_fields}
        if "timestamp" in row:
            rows.append(row)
    if not rows:
        raise ValueError(f"Aucun enregistrement 'record' trouvé dans {path}")

    summary_keys = (
        "total_distance",
        "official_distance",
        "total_elapsed_time",
        "total_timer_time",
        "total_strokes",
        "total_work",
        "avg_power",
        "max_power",
        "avg_cadence",
        "max_cadence",
        "avg_speed",
        "avg_heart_rate",
        "max_heart_rate",
    )
    session_summary: Dict[str, Any] = {}
    for sess in fitfile.get_messages("session"):
        native_s: Dict[str, Any] = {}
        dev_s: Dict[str, Any] = {}
        for field in sess:
            if field.value is None or field.name not in summary_keys:
                continue
            if type(field.field).__name__ == "DevField":
                dev_s[field.name] = field.value
            else:
                native_s[field.name] = field.value
        merged = {**native_s, **dev_s} if prefer_dev_fields else {**dev_s, **native_s}
        session_summary.update(merged)

    for prof in fitfile.get_messages("user_profile"):
        for field in prof:
            if field.value is not None and field.name == "resting_heart_rate":
                session_summary["resting_heart_rate"] = float(field.value)

    return pd.DataFrame(rows), session_summary


def load_smartrow(path: Path) -> Tuple[pd.DataFrame, Dict[str, Any]]:
    """Charge un export SmartRow (.csv ou .fit) et harmonise les unités."""
    ext = path.suffix.lower()
    session_summary: Dict[str, Any] = {}
    if ext == ".fit":
        raw, session_summary = _load_fit_records(path, prefer_dev_fields=False)
        fmt = "FIT"
    else:
        sep, decimal = _detect_csv_format(path)
        raw = pd.read_csv(path, sep=sep, decimal=decimal, encoding="utf-8-sig")
        raw.columns = [c.strip() for c in raw.columns]
        fmt = f"CSV(sep='{sep}', dec='{decimal}')"

    out = pd.DataFrame(index=raw.index)

    ts_col = _find_col(raw, ["Timestamp (UTC)", "timestamp", "time", "datetime"])
    sec_col = _find_col(raw, ["Second (#)", "seconds", "elapsed_time"])
    if ts_col is not None:
        out["timestamp"] = pd.to_datetime(raw[ts_col], utc=True, errors="coerce")
    elif sec_col is not None:
        sec = _to_numeric(raw[sec_col])
        out["timestamp"] = pd.to_datetime(sec, unit="s", origin="unix", utc=True)
    else:
        raise ValueError(f"Aucune colonne d'horodatage trouvée dans {path}")

    mapping = {
        "spm": ["Stroke rate (SPM)", "stroke_rate", "spm", "cadence"],
        "stroke_count": ["Stroke (#)", "stroke_count", "strokes"],
        "power_w": ["Actual power (W)", "power", "power_w", "watts"],
        "pace_s": ["Actual split (s)", "pace", "split", "pace_s"],
        "distance_m": ["Distance (m)", "distance", "distance_m"],
        "stroke_work_j": ["Work (J)", "work", "stroke_work"],
        "stroke_length_cm": ["Stroke length", "Stroke length (cm)", "stroke_length", "handle_length"],
        "heart_rate_bpm": ["Heart rate (bpm)", "heart_rate", "hr"],
    }

    present_cols: Dict[str, str] = {}
    for canon, cands in mapping.items():
        col = _find_col(raw, cands)
        if col is not None:
            vals = _to_numeric(raw[col])
            # Si longueur en mètres (< 3.0), convertir en cm
            if canon == "stroke_length_cm" and vals.dropna().gt(0).any() and vals[vals > 0].median() < 3.0:
                vals = vals * 100.0
            out[canon] = vals
            present_cols[canon] = col

    # Allure (/500m) depuis vitesse FIT ou formule standard SmartRow/Concept2 si absente
    if "pace_s" not in out:
        speed_col = _find_col(raw, ["enhanced_speed", "speed"])
        if speed_col is not None:
            spd = _to_numeric(raw[speed_col])
            out["pace_s"] = np.where(spd > 0, 500.0 / spd, np.nan)
            present_cols["pace_s"] = f"derived: 500/{speed_col}"
        elif "power_w" in out:
            pwr = out["power_w"].to_numpy(dtype=float)
            out["pace_s"] = np.where(
                pwr > 0,
                500.0 * ((CURRENT_ALGO["ERG_DRAG_CONST"] / np.maximum(pwr, 1e-6)) ** (1.0 / 3.0)),
                np.nan,
            )
            present_cols["pace_s"] = "derived: 500*(2.80/Power)^(1/3)"

    # Travail par coup (J) dérivé de Puissance et Cadence si absent (ex. export FIT)
    if "stroke_work_j" not in out and {"power_w", "spm"}.issubset(out.columns):
        pwr = out["power_w"].to_numpy(dtype=float)
        spm = out["spm"].to_numpy(dtype=float)
        out["stroke_work_j"] = np.where(
            (pwr > 0) & (spm > 0),
            (pwr * 60.0) / np.maximum(spm, 1e-6),
            np.nan,
        )
        present_cols["stroke_work_j"] = "derived: Power*60/SPM"

    # Force max depuis la courbe de force #0 (N) .. #24 (N)
    force_curve_cols = [c for c in raw.columns if c.startswith("#") and "(N)" in c]
    peak_col = _find_col(raw, ["Peak force (N)", "peak_force", "force_max", "max_force"])
    if peak_col is not None:
        out["peak_force_n"] = _to_numeric(raw[peak_col])
        present_cols["peak_force_n"] = peak_col
    elif force_curve_cols:
        force_mat = raw[force_curve_cols].apply(_to_numeric)
        out["peak_force_n"] = force_mat.max(axis=1)
        present_cols["peak_force_n"] = f"max({force_curve_cols[0]}..{force_curve_cols[-1]})"

    # Qualité du coup SmartRow (facteur de forme = Work / (PeakForce * Length_m) * 100)
    qual_col = _find_col(raw, ["Stroke quality", "stroke_quality", "quality"])
    if qual_col is not None:
        out["stroke_quality_pct"] = _to_numeric(raw[qual_col])
        present_cols["stroke_quality_pct"] = qual_col
    elif {"stroke_work_j", "peak_force_n", "stroke_length_cm"}.issubset(out.columns):
        denom = out["peak_force_n"] * (out["stroke_length_cm"] / 100.0)
        out["stroke_quality_pct"] = np.where(denom > 0, (out["stroke_work_j"] / denom) * 100.0, np.nan)
        present_cols["stroke_quality_pct"] = "derived: 100*Work/(PeakForce*Length_m)"

    out = out.dropna(subset=["timestamp"]).sort_values("timestamp").reset_index(drop=True)
    # Supprimer les éventuels doublons d'horodatage en gardant le dernier
    out = out.drop_duplicates(subset=["timestamp"], keep="last").reset_index(drop=True)

    dt_series = out["timestamp"].diff().dt.total_seconds()
    dt_med = float(dt_series.dropna().median()) if len(out) > 1 else np.nan

    # Nombre de coups cumulés si absent (ex. export FIT SmartRow à 1 record/coup)
    if "stroke_count" not in out and "spm" in out and len(out) > 1:
        spm_pos = out["spm"][out["spm"] > 0]
        spm_med = float(spm_pos.median()) if len(spm_pos) > 0 else np.nan
        expected_stroke_dt = (60.0 / spm_med) if (np.isfinite(spm_med) and spm_med > 0) else np.nan
        if (
            np.isfinite(dt_med)
            and np.isfinite(expected_stroke_dt)
            and abs(dt_med - expected_stroke_dt) / expected_stroke_dt <= 0.25
        ):
            out["stroke_count"] = np.arange(1, len(out) + 1, dtype=float)
            present_cols["stroke_count"] = "derived: 1_record_per_stroke"
        else:
            dt_fill = dt_series.fillna(0.0).clip(lower=0.0)
            spm_clean = out["spm"].fillna(0.0).clip(lower=0.0)
            out["stroke_count"] = (spm_clean * dt_fill / 60.0).cumsum()
            present_cols["stroke_count"] = "derived: cumsum(SPM*dt/60)"

    meta = {
        "path": str(path),
        "format": fmt,
        "rows": len(out),
        "median_dt_s": dt_med,
        "start_utc": out["timestamp"].iloc[0].isoformat(),
        "end_utc": out["timestamp"].iloc[-1].isoformat(),
        "duration_s": float((out["timestamp"].iloc[-1] - out["timestamp"].iloc[0]).total_seconds()),
        "columns_mapped": present_cols,
        "raw_total_distance_m": float(out["distance_m"].iloc[-1]) if "distance_m" in out else None,
        "raw_total_strokes": float(out["stroke_count"].iloc[-1]) if "stroke_count" in out else None,
        "fit_session": session_summary or None,
    }
    return out, meta


def load_garmin(path: Path) -> Tuple[pd.DataFrame, Dict[str, Any]]:
    """Charge un export Garmin (.csv ou .fit) et harmonise les unités."""
    ext = path.suffix.lower()
    session_summary: Dict[str, Any] = {}
    if ext == ".fit":
        raw, session_summary = _load_fit_records(path, prefer_dev_fields=True)
        fmt = "FIT"
    else:
        sep, decimal = _detect_csv_format(path)
        raw = pd.read_csv(path, sep=sep, decimal=decimal, encoding="utf-8-sig")
        raw.columns = [c.strip() for c in raw.columns]
        fmt = f"CSV(sep='{sep}', dec='{decimal}')"

    out = pd.DataFrame(index=raw.index)
    ts_col = _find_col(raw, ["timestamp", "Timestamp (UTC)", "time", "datetime"])
    if ts_col is None:
        raise ValueError(f"Aucune colonne d'horodatage trouvée dans {path}")
    out["timestamp"] = pd.to_datetime(raw[ts_col], utc=True, errors="coerce")

    mapping = {
        "spm": ["x_stroke_rate_0_9", "stroke_rate", "spm", "cadence"],
        "stroke_count": ["x_stroke_count_0_12", "stroke_count", "total_strokes", "strokes"],
        "power_w": ["x_power_0_8", "power", "instant_power", "watts"],
        "pace_s": ["x_instant_pace_0_10", "instant_pace", "pace", "pace_s"],
        "distance_m": ["x_distance_0_11", "distance_m", "distance"],
        "peak_force_n": ["x_stroke_force_0_13", "stroke_force", "peak_force", "force"],
        "stroke_work_j": ["x_stroke_work_0_14", "stroke_work", "work"],
        "stroke_length_cm": ["x_handle_length_0_15", "handle_length", "stroke_length"],
        "stroke_quality_pct": ["x_stroke_quality_0_16", "stroke_quality", "quality"],
        "heart_rate_bpm": ["heart_rate", "wrist_heart_rate", "hr"],
        # Trace calibration poignet optionnelle (IDs FIT 26..31)
        "wrist_spm": ["x_wrist_spm_x10_0_26", "wrist_spm_x10", "wrist_spm"],
        "wrist_aeff": ["x_wrist_aeff_0_27", "wrist_aeff"],
        "wrist_drive_impulse": ["x_wrist_drive_impulse_0_28", "wrist_drive_impulse"],
        "wrist_drive_peak": ["x_wrist_drive_peak_0_29", "wrist_drive_peak"],
        "wrist_drive_ms": ["x_wrist_drive_ms_0_30", "wrist_drive_ms"],
        "wrist_tilt_deg": ["x_wrist_tilt_deg_0_31", "wrist_tilt_deg"],
    }

    present_cols: Dict[str, str] = {}
    for canon, cands in mapping.items():
        col = _find_col(raw, cands)
        if col is not None:
            vals = _to_numeric(raw[col])
            col_l = col.strip().lower()
            pos_vals = vals[vals > 0].dropna()
            if canon == "stroke_length_cm" and len(pos_vals) > 0 and pos_vals.median() < 3.0:
                vals = vals * 100.0
            elif canon == "wrist_spm":
                if "x10" in col_l or fmt == "FIT" or (len(pos_vals) > 0 and pos_vals.median() > 60.0):
                    vals = vals / 10.0
            elif canon in ("wrist_aeff", "wrist_drive_peak"):
                if fmt == "FIT" or col_l.startswith("x_wrist_") or (len(pos_vals) > 0 and pos_vals.median() > 25.0):
                    vals = vals / 100.0
            elif canon == "wrist_drive_impulse":
                if fmt == "FIT" or col_l.startswith("x_wrist_") or (len(pos_vals) > 0 and pos_vals.median() > 15.0):
                    vals = vals / 100.0
            out[canon] = vals
            present_cols[canon] = col

    out = out.dropna(subset=["timestamp"]).sort_values("timestamp").reset_index(drop=True)
    out = out.drop_duplicates(subset=["timestamp"], keep="last").reset_index(drop=True)

    wrist_trace_cols = [
        c for c in ("wrist_spm", "wrist_aeff", "wrist_drive_impulse", "wrist_drive_peak", "wrist_drive_ms", "wrist_tilt_deg")
        if c in out.columns and out[c].dropna().gt(0).any()
    ]
    dt_med = float(out["timestamp"].diff().dt.total_seconds().dropna().median()) if len(out) > 1 else np.nan
    meta = {
        "path": str(path),
        "format": fmt,
        "rows": len(out),
        "median_dt_s": dt_med,
        "start_utc": out["timestamp"].iloc[0].isoformat(),
        "end_utc": out["timestamp"].iloc[-1].isoformat(),
        "duration_s": float((out["timestamp"].iloc[-1] - out["timestamp"].iloc[0]).total_seconds()),
        "columns_mapped": present_cols,
        "has_wrist_trace": len(wrist_trace_cols) > 0,
        "wrist_trace_columns": wrist_trace_cols,
        "raw_total_distance_m": float(out["distance_m"].iloc[-1]) if "distance_m" in out else None,
        "raw_total_strokes": float(out["stroke_count"].iloc[-1]) if "stroke_count" in out else None,
        "fit_session": session_summary or None,
    }
    return out, meta


def load_shadow_fit(
    path: Path,
    algo: Optional[Dict[str, float]] = None,
) -> Tuple[pd.DataFrame, Dict[str, Any], pd.DataFrame, Dict[str, Any]]:
    """
    Charge un fichier .fit unique enregistré en mode Shadow (montre connectée en BLE au SmartRow
    avec wristCalibrationTrace >= 1).
    Extrait :
      - sr_df : vérité terrain SmartRow (champs power, stroke_rate, instant_pace, distance, ...)
      - gm_df : signaux poignet Garmin (champs wrist_spm_x10, wrist_aeff, wrist_drive_*, wrist_tilt_deg)
                sur les exactement mêmes horodatages (lag = 0 s garanti).
    """
    c = algo if algo is not None else CURRENT_ALGO
    raw, session_summary = _load_fit_records(path, prefer_dev_fields=True)

    ts_col = _find_col(raw, ["timestamp", "Timestamp (UTC)", "time", "datetime"])
    if ts_col is None:
        raise ValueError(f"Aucune colonne d'horodatage trouvée dans {path}")
    ts = pd.to_datetime(raw[ts_col], utc=True, errors="coerce")

    sr_mapping = {
        "spm": ["x_stroke_rate_0_9", "stroke_rate", "spm", "cadence"],
        "stroke_count": ["x_stroke_count_0_12", "stroke_count", "total_strokes", "strokes"],
        "power_w": ["x_power_0_8", "power", "instant_power", "watts"],
        "pace_s": ["x_instant_pace_0_10", "instant_pace", "pace", "pace_s"],
        "distance_m": ["x_distance_0_11", "distance_m", "distance"],
        "peak_force_n": ["x_stroke_force_0_13", "stroke_force", "peak_force", "force"],
        "stroke_work_j": ["x_stroke_work_0_14", "stroke_work", "work"],
        "stroke_length_cm": ["x_handle_length_0_15", "handle_length", "stroke_length"],
        "stroke_quality_pct": ["x_stroke_quality_0_16", "stroke_quality", "quality"],
    }
    sr_out = pd.DataFrame({"timestamp": ts})
    sr_cols: Dict[str, str] = {}
    for canon, cands in sr_mapping.items():
        col = _find_col(raw, cands)
        if col is not None:
            vals = _to_numeric(raw[col])
            pos_vals = vals[vals > 0].dropna()
            if canon == "stroke_length_cm" and len(pos_vals) > 0 and pos_vals.median() < 3.0:
                vals = vals * 100.0
            sr_out[canon] = vals
            sr_cols[canon] = col

    gm_mapping = {
        "wrist_spm": ["x_wrist_spm_x10_0_26", "wrist_spm_x10", "wrist_spm"],
        "wrist_aeff": ["x_wrist_aeff_0_27", "wrist_aeff"],
        "wrist_drive_impulse": ["x_wrist_drive_impulse_0_28", "wrist_drive_impulse"],
        "wrist_drive_peak": ["x_wrist_drive_peak_0_29", "wrist_drive_peak"],
        "wrist_drive_ms": ["x_wrist_drive_ms_0_30", "wrist_drive_ms"],
        "wrist_tilt_deg": ["x_wrist_tilt_deg_0_31", "wrist_tilt_deg"],
        "heart_rate_bpm": ["heart_rate", "wrist_heart_rate", "hr"],
    }
    gm_out = pd.DataFrame({"timestamp": ts})
    gm_cols: Dict[str, str] = {}
    for canon, cands in gm_mapping.items():
        col = _find_col(raw, cands)
        if col is not None:
            vals = _to_numeric(raw[col])
            if canon == "wrist_spm":
                vals = vals / 10.0
            elif canon in ("wrist_aeff", "wrist_drive_impulse", "wrist_drive_peak"):
                vals = vals / 100.0
            gm_out[canon] = vals
            gm_cols[canon] = col

    wrist_present = [
        k for k in ("wrist_spm", "wrist_aeff", "wrist_drive_impulse", "wrist_drive_peak", "wrist_drive_ms", "wrist_tilt_deg")
        if k in gm_out.columns and gm_out[k].dropna().gt(0).any()
    ]
    if not wrist_present:
        raise ValueError(
            f"Le fichier Shadow {path} ne contient aucun champ wrist_* (IDs 26..31). "
            "Activez wristCalibrationTrace = 1 ou 2 dans les réglages Connect IQ avant d'enregistrer la séance."
        )

    sr_out = sr_out.dropna(subset=["timestamp"]).sort_values("timestamp").drop_duplicates(subset=["timestamp"], keep="last").reset_index(drop=True)
    gm_out = gm_out.dropna(subset=["timestamp"]).sort_values("timestamp").drop_duplicates(subset=["timestamp"], keep="last").reset_index(drop=True)

    # Synthétiser les sorties FTMS montre actuelles (.mc) à partir des capteurs wrist_* pour les tableaux [3]..[8]
    spm_w = gm_out["wrist_spm"].to_numpy(dtype=float) if "wrist_spm" in gm_out else np.zeros(len(gm_out))
    gm_out["spm"] = spm_w
    aeff_w = gm_out["wrist_aeff"].to_numpy(dtype=float) if "wrist_aeff" in gm_out else np.full(len(gm_out), c["CAL_REF_ACCEL_MS2"])
    aeff_pos = aeff_w[np.isfinite(aeff_w) & (aeff_w > 0)]
    aeff_fill = float(np.median(aeff_pos)) if len(aeff_pos) > 0 else float(c["CAL_REF_ACCEL_MS2"])
    aeff_clean = np.where(np.isfinite(aeff_w) & (aeff_w > 0), aeff_w, aeff_fill)

    active = np.isfinite(spm_w) & (spm_w >= c["MIN_SPM"])
    spm_clip = np.clip(np.where(active, spm_w, c["MIN_SPM"]), c["MIN_SPM"], c["MAX_SPM"])
    base = np.empty(len(gm_out), dtype=float)
    b = float(aeff_clean[0])
    for i in range(len(gm_out)):
        if active[i]:
            alpha_1hz = min(0.5, max(1e-4, float(c["AEFF_SESSION_BASE_ALPHA"]) * (float(spm_clip[i]) / 60.0)))
            b = (1.0 - alpha_1hz) * b + alpha_1hz * float(aeff_clean[i])
        base[i] = max(b, float(c["AEFF_SESSION_BASE_MIN"]))
    ratio = np.clip(aeff_clean / base, float(c["AEFF_RATIO_MIN"]), float(c["AEFF_RATIO_MAX"]))
    v_boat = (
        float(c["CAL_REF_BOAT_SPEED_MS"])
        * ((spm_clip / float(c["CAL_REF_SPM"])) ** float(c["CAL_SPM_EXP"]))
        * (ratio ** float(c["CAL_ACCEL_EXP"]))
    )
    watts = np.where(active, np.clip(float(c["ERG_DRAG_CONST"]) * (v_boat ** 3) * float(c["POWER_CALIBRATION_FACTOR"]), 0.0, float(c["MAX_WATTS"])), 0.0)
    watts_int = np.floor(watts + 0.5)
    pace_s = np.where(watts_int > 0, np.floor(500.0 * ((float(c["ERG_DRAG_CONST"]) / np.maximum(watts_int, 1.0)) ** (1.0 / 3.0)) + 0.5), np.nan)
    dt_s = gm_out["timestamp"].diff().dt.total_seconds().fillna(1.0).clip(lower=0.0, upper=10.0).to_numpy(dtype=float)
    speed = np.minimum(np.where(watts_int > 0, (watts_int / float(c["ERG_DRAG_CONST"])) ** (1.0 / 3.0), 0.0), 8.33)
    dist_m = np.cumsum(speed * dt_s)

    gm_out["power_w"] = watts_int
    gm_out["pace_s"] = pace_s
    gm_out["distance_m"] = dist_m
    gm_out["stroke_count"] = np.cumsum(np.where(active, spm_w * dt_s / 60.0, 0.0))

    dt_med = float(sr_out["timestamp"].diff().dt.total_seconds().dropna().median()) if len(sr_out) > 1 else np.nan
    sr_meta = {
        "path": str(path),
        "format": "FIT-SHADOW (SmartRow BLE)",
        "rows": len(sr_out),
        "median_dt_s": dt_med,
        "start_utc": sr_out["timestamp"].iloc[0].isoformat(),
        "end_utc": sr_out["timestamp"].iloc[-1].isoformat(),
        "duration_s": float((sr_out["timestamp"].iloc[-1] - sr_out["timestamp"].iloc[0]).total_seconds()),
        "columns_mapped": sr_cols,
        "raw_total_distance_m": float(sr_out["distance_m"].iloc[-1]) if "distance_m" in sr_out else None,
        "raw_total_strokes": float(sr_out["stroke_count"].iloc[-1]) if "stroke_count" in sr_out else None,
        "fit_session": session_summary or None,
    }
    gm_meta = {
        "path": str(path),
        "format": "FIT-SHADOW (Capteurs Poignet)",
        "rows": len(gm_out),
        "median_dt_s": dt_med,
        "start_utc": gm_out["timestamp"].iloc[0].isoformat(),
        "end_utc": gm_out["timestamp"].iloc[-1].isoformat(),
        "duration_s": float((gm_out["timestamp"].iloc[-1] - gm_out["timestamp"].iloc[0]).total_seconds()),
        "columns_mapped": gm_cols,
        "has_wrist_trace": True,
        "wrist_trace_columns": wrist_present,
        "raw_total_distance_m": float(gm_out["distance_m"].iloc[-1]) if "distance_m" in gm_out else None,
        "raw_total_strokes": float(gm_out["stroke_count"].iloc[-1]) if "stroke_count" in gm_out else None,
        "fit_session": session_summary or None,
    }
    return sr_out, sr_meta, gm_out, gm_meta


def load_fit_accelerometer_25hz(path: Path) -> Optional[pd.DataFrame]:
    """
    Lit les messages FIT 'accelerometer_data' (enregistrés par SensorLogger en Mode 2).
    Retourne un DataFrame (t_s, x_mg, y_mg, z_mg) ou None s'il n'y a pas de données 25 Hz.
    """
    if FitFile is None or path.suffix.lower() != ".fit":
        return None
    fitfile = FitFile(str(path))
    rows: List[Tuple[float, float, float, float]] = []
    t0_s: Optional[float] = None
    for msg in fitfile.get_messages("accelerometer_data"):
        vals = {f.name: f.value for f in msg if f.value is not None}
        ts = vals.get("timestamp")
        xs = vals.get("calibrated_accel_x") or vals.get("accel_x")
        ys = vals.get("calibrated_accel_y") or vals.get("accel_y")
        zs = vals.get("calibrated_accel_z") or vals.get("accel_z")
        if ts is None or xs is None or ys is None or zs is None:
            continue
        if not isinstance(xs, (list, tuple)):
            xs, ys, zs = [xs], [ys], [zs]
        ts_ms = float(vals.get("timestamp_ms", 0.0))
        base_s = pd.Timestamp(ts, tz="UTC").timestamp() + ts_ms / 1000.0
        if t0_s is None:
            t0_s = base_s
        offsets = vals.get("sample_time_offset")
        if not isinstance(offsets, (list, tuple)):
            offsets = [i * 40.0 for i in range(len(xs))]
        # calibrated_accel_* est parfois en g (<= 20) tandis que accel_* est en mG (~1000)
        scale = 1000.0 if ("calibrated_accel_x" in vals and np.median(np.abs(xs)) < 20.0) else 1.0
        n_s = min(len(xs), len(ys), len(zs), len(offsets))
        for i in range(n_s):
            t_rel = (base_s - t0_s) + float(offsets[i]) / 1000.0
            rows.append((t_rel, float(xs[i]) * scale, float(ys[i]) * scale, float(zs[i]) * scale))
    if not rows:
        return None
    df = pd.DataFrame(rows, columns=["t_s", "x_mg", "y_mg", "z_mg"]).sort_values("t_s").reset_index(drop=True)
    if len(df) >= 50:
        diffs = np.diff(df["t_s"].to_numpy(dtype=float))
        pos_diffs = diffs[diffs > 1e-6]
        if len(pos_diffs) > 0:
            med_dt = float(np.median(pos_diffs))
            if med_dt < 0.025:
                step = max(1, int(round((1.0 / med_dt) / 25.0)))
                if step > 1:
                    df = df.iloc[::step].reset_index(drop=True)
    return df


def estimate_dynamic_power_from_zupt(
    spm: float,
    zupt_len_m: float,
    zupt_vpull_ms: float,
    algo: Optional[Dict[str, float]] = None,
) -> float:
    """
    Parité exacte avec WristRowerEstimator.estimateDynamicPowerFromZupt() en Monkey C.
    Rejette (0 W) toute cadence < MIN_SPM ou cycle sous les seuils ZUPT anti-secousse.
    """
    c = algo if algo is not None else CURRENT_ALGO
    min_spm = float(c.get("MIN_SPM", 10.0))
    max_spm = float(c.get("MAX_SPM", 44.0))
    min_len = float(c.get("ZUPT_MIN_STROKE_LEN_M", 0.45))
    min_vp = float(c.get("ZUPT_MIN_PULL_VEL_MS", 0.65))
    if spm < min_spm or zupt_len_m < min_len or zupt_vpull_ms < min_vp:
        return 0.0
    eff_spm = min(max_spm, spm)
    ref_len = float(c.get("CAL_REF_STROKE_LEN_M", 1.55))
    len_ratio = float(np.clip(zupt_len_m / ref_len, float(c.get("STROKE_LEN_RATIO_MIN", 0.55)), float(c.get("STROKE_LEN_RATIO_MAX", 1.55))))
    ref_vp = float(c.get("CAL_REF_VPULL_MS", 2.20))
    vp_ratio = float(np.clip(zupt_vpull_ms / ref_vp, float(c.get("VPULL_RATIO_MIN", 0.55)), float(c.get("VPULL_RATIO_MAX", 1.70))))
    v_boat = (
        float(c.get("CAL_REF_BOAT_SPEED_MS", 3.815))
        * ((eff_spm / float(c.get("CAL_REF_SPM", 24.0))) ** float(c.get("CAL_SPM_EXP", 0.585)))
        * (len_ratio ** float(c.get("CAL_STROKE_LEN_EXP", 0.550)))
        * (vp_ratio ** float(c.get("CAL_VPULL_EXP", 0.080)))
    )
    watts = float(c.get("ERG_DRAG_CONST", 2.80)) * (v_boat ** 3) * float(c.get("POWER_CALIBRATION_FACTOR", 0.607))
    return float(np.clip(watts, 0.0, float(c.get("MAX_WATTS", 250.0))))


def _median3_scalar(a: float, b: float, c: float) -> float:
    if a > b:
        if b > c:
            return b
        return c if a > c else a
    if a > c:
        return a
    return c if b > c else b


def replay_wrist_estimator_25hz(
    accel_df: pd.DataFrame,
    algo: Optional[Dict[str, float]] = None,
    mode: str = "legacy",
    *,
    return_strokes: bool = False,
) -> Dict[str, Any]:
    """
    Rejoue fidèlement en Python la détection de coups de WristRowerEstimator.processAccelSamples()
    sur un flux accéléromètre 25 Hz (Mode 2 SensorLogger).
    Supporte :
      - mode='legacy' (norme 3D dynamique)
      - mode='horizontal_signed' (projection horizontale + axe principal de tirage)
      - mode='zupt_cycle' (parité complète Monkey C : double intégration ZUPT L_p2p + vPull
        + porte anti-secousse/anti-rotation pythagoricienne sur cycle complet).
    """
    if mode not in ("legacy", "horizontal_signed", "zupt_cycle"):
        raise ValueError(f"Mode replay invalide : {mode}")
    c = algo if algo is not None else CURRENT_ALGO
    if accel_df is None or len(accel_df) < 25:
        return {"status": "empty", "mode": mode, "n_samples": 0}

    t = accel_df["t_s"].to_numpy(dtype=float)
    x = accel_df["x_mg"].to_numpy(dtype=float)
    y = accel_df["y_mg"].to_numpy(dtype=float)
    z = accel_df["z_mg"].to_numpy(dtype=float)
    duration_s = float(t[-1] - t[0]) if len(t) > 1 else 0.0
    rate = float((len(t) - 1) / duration_s) if duration_s > 0.5 else 25.0
    rate = float(np.clip(rate, 20.0, 32.0))
    dt = 1.0 / rate

    if mode == "zupt_cycle":
        mg_to_ms2 = 0.00980665
        zupt_buf_size = 240
        zupt_min_len = float(c.get("ZUPT_MIN_STROKE_LEN_M", 0.45))
        zupt_min_vp = float(c.get("ZUPT_MIN_PULL_VEL_MS", 0.65))
        zupt_min_lin_frac = float(c.get("ZUPT_MIN_LIN_ACCEL_FRAC", 0.10))
        zupt_min_lin_ratio = float(c.get("ZUPT_MIN_LIN_RATIO", 0.60))
        zupt_len_ratio = float(c.get("ZUPT_LEN_TO_HANDLE_RATIO", 1.38))
        min_handle_m = float(c.get("MIN_HANDLE_LENGTH_M", 0.55))
        max_handle_m = float(c.get("MAX_HANDLE_LENGTH_M", 1.25))
        lin_thresh_byte = int((30.0 / 5.0) + 0.5)

        cyc_proj = [0.0] * zupt_buf_size
        cyc_mag = [0] * zupt_buf_size
        cyc_exp = [0] * zupt_buf_size
        cyc_widx = 0
        cyc_total = 0

        gx, gy, gz = float(x[0]), float(y[0]), float(z[0])
        ux = uy = uz = 0.0
        pull_init = False
        prev_neg_braking = False
        smooth_buf = [0.0] * 4
        smooth_idx = smooth_count = 0
        smooth_sum = 0.0
        period_buf = [0.0] * 3
        period_idx = period_count = 0
        len_buf = [0.0] * 3
        len_idx = len_count = 0
        vp_buf = [0.0] * 3
        vp_idx = vp_count = 0

        in_drive = False
        drive_samples = raw_active = drive_start = 0
        drive_impulse = drive_peak = w_sample_sum = w_sum = below_imp = 0.0
        below_end = rec_samples = 0
        rec_accel_sum = 0.0
        has_first = False
        sample_counter = 0
        last_center = 0.0
        prev_drive_start = 0
        last_period = 2.4
        ref_period = 0.0
        outlier_run = consec = rejected_zupt = 0
        sm_spm = sm_len = sm_vp = 0.0
        max_drive_samples = int(1.80 * rate + 0.5)
        end_hold_samples = max(2, int((2.0 * rate / 25.0) + 0.5))
        strokes_z: List[Dict[str, float]] = []

        for idx in range(len(t)):
            sample_counter += 1
            fx, fy, fz = float(x[idx]), float(y[idx]), float(z[idx])
            is_spike = abs(fx) > 4000.0 or abs(fy) > 4000.0 or abs(fz) > 4000.0
            fx = max(-4000.0, min(4000.0, fx))
            fy = max(-4000.0, min(4000.0, fy))
            fz = max(-4000.0, min(4000.0, fz))
            raw_mag2 = fx * fx + fy * fy + fz * fz
            mag_err = abs(math.sqrt(raw_mag2) - 1000.0)
            if not is_spike:
                tau_g = 0.65
                if in_drive or prev_neg_braking or mag_err > 180.0:
                    tau_g = 2.00
                elif mag_err <= 140.0 and raw_mag2 > 40000.0:
                    gn2c = gx * gx + gy * gy + gz * gz
                    if gn2c > 40000.0:
                        dot_g = fx * gx + fy * gy + fz * gz
                        if dot_g <= 0.0 or (dot_g * dot_g) < (0.8836 * raw_mag2 * gn2c):
                            tau_g = 0.35
                ag = min(0.45, dt / tau_g)
                gx += (fx - gx) * ag
                gy += (fy - gy) * ag
                gz += (fz - gz) * ag

            dx = (fx - gx) * mg_to_ms2
            dy = (fy - gy) * mg_to_ms2
            dz = (fz - gz) * mg_to_ms2
            gn2 = gx * gx + gy * gy + gz * gz
            has_g = False
            ghx = ghy = ghz = 0.0
            hx, hy, hz = dx, dy, dz
            if gn2 > 40000.0:
                inv_g = 1.0 / math.sqrt(gn2)
                ghx, ghy, ghz = gx * inv_g, gy * inv_g, gz * inv_g
                has_g = True
                a_dot_g = dx * ghx + dy * ghy + dz * ghz
                hx = dx - a_dot_g * ghx
                hy = dy - a_dot_g * ghy
                hz = dz - a_dot_g * ghz

            h_norm = math.sqrt(hx * hx + hy * hy + hz * hz)
            proj = 0.0
            if not pull_init:
                if (not is_spike) and h_norm >= 2.20:
                    ux, uy, uz = hx / h_norm, hy / h_norm, hz / h_norm
                    pull_init = True
                    proj = h_norm
            else:
                proj = hx * ux + hy * uy + hz * uz
                if (not is_spike) and h_norm >= 2.20:
                    hux, huy, huz = hx / h_norm, hy / h_norm, hz / h_norm
                    elapsed_s = ((sample_counter - last_center) / rate) if last_center > 0 else 0.0
                    can_reanchor = (not in_drive) and (elapsed_s >= 3.0)
                    reanchored = False
                    if can_reanchor and (proj < -2.20 or abs(proj) < 0.35 * h_norm):
                        ux, uy, uz = hux, huy, huz
                        proj = h_norm
                        reanchored = True
                    elif proj > 0.0:
                        ux = 0.92 * ux + 0.08 * hux
                        uy = 0.92 * uy + 0.08 * huy
                        uz = 0.92 * uz + 0.08 * huz
                    if reanchored or proj > 0.0:
                        if has_g:
                            u_dot_g = ux * ghx + uy * ghy + uz * ghz
                            ux -= u_dot_g * ghx
                            uy -= u_dot_g * ghy
                            uz -= u_dot_g * ghz
                        un2 = ux * ux + uy * uy + uz * uz
                        if un2 > 1e-6:
                            inv_u = 1.0 / math.sqrt(un2)
                            ux *= inv_u
                            uy *= inv_u
                            uz *= inv_u
                            proj = hx * ux + hy * uy + hz * uz
                        else:
                            pull_init = False
                            prev_neg_braking = False
                            proj = 0.0
            if not is_spike:
                prev_neg_braking = pull_init and (proj < -1.80)

            cyc_proj[cyc_widx] = 0.0 if is_spike else proj
            if is_spike:
                cyc_mag[cyc_widx] = 0
                cyc_exp[cyc_widx] = 0
            else:
                cyc_mag[cyc_widx] = max(0, min(255, int((mag_err / 5.0) + 0.5)))
                h_mg = h_norm / mg_to_ms2
                exp_err = math.sqrt(1000000.0 + h_mg * h_mg) - 1000.0
                cyc_exp[cyc_widx] = max(0, min(255, int((exp_err / 5.0) + 0.5)))
            cyc_widx = (cyc_widx + 1) % zupt_buf_size
            if cyc_total < zupt_buf_size:
                cyc_total += 1

            a_pull = max(0.0, proj) if pull_init else h_norm
            smooth_sum -= smooth_buf[smooth_idx]
            smooth_buf[smooth_idx] = a_pull
            smooth_sum += a_pull
            smooth_idx = (smooth_idx + 1) % 4
            if smooth_count < 4:
                smooth_count += 1
            a_sm = smooth_sum / float(smooth_count)

            start_th = 1.55 if consec >= 3 else 2.00
            raw_act_th = 1.40 if consec >= 3 else 1.80

            def _finalize_z(eff_samples: int, eff_imp: float, center: float) -> bool:
                nonlocal has_first, last_center, prev_drive_start, last_period, ref_period, outlier_run
                nonlocal consec, rejected_zupt, sm_spm, sm_len, sm_vp
                nonlocal period_idx, period_count, len_idx, len_count, vp_idx, vp_count

                drive_s = eff_samples * dt
                raw_act_s = raw_active * dt
                if drive_s < 0.26 or drive_s > 1.80 or raw_act_s < 0.16:
                    return False
                min_pk = 2.30 if consec >= 3 else 3.00
                if drive_peak < min_pk or eff_imp < 0.50:
                    return False

                is_first = False
                is_harm = False
                is_outlier = False
                period_s = last_period
                if last_center <= 0.0:
                    is_first = True
                else:
                    cycle_s = (center - last_center) / rate
                    if cycle_s < 1.35:
                        return False
                    harm_ref = ref_period if ref_period > 0.0 else last_period
                    if consec >= 2 and harm_ref > 0.0:
                        ratio = cycle_s / harm_ref
                        n_mult = int(ratio + 0.5)
                        if 2 <= n_mult <= 3 and abs(ratio - n_mult) <= 0.30:
                            sub = cycle_s / n_mult
                            if 1.35 <= sub <= 6.0:
                                period_s = sub
                                is_harm = True
                    if not is_harm:
                        if cycle_s > 6.0:
                            is_first = True
                        else:
                            period_s = cycle_s
                            if (rec_samples * dt) < 0.15 or (drive_s / period_s) > 0.78:
                                return False
                            if rec_samples > 0:
                                rec_mean = rec_accel_sum / rec_samples
                                if rec_mean > 0.1 and drive_peak < rec_mean * 1.35:
                                    return False
                            if consec >= 3 and ref_period > 0.0 and cycle_s > ref_period * 1.35:
                                outlier_run += 1
                                if outlier_run < 3:
                                    is_outlier = True
                                    period_s = ref_period

                if is_first:
                    has_first = True
                    last_center = center
                    prev_drive_start = drive_start
                    consec = 1
                    period_idx = period_count = 0
                    return True

                n_cyc = drive_start - prev_drive_start
                age_prev = sample_counter - prev_drive_start
                if n_cyc < 20 or age_prev >= zupt_buf_size or age_prev >= cyc_total:
                    prev_drive_start = drive_start
                    last_center = center
                    rejected_zupt += 1
                    return False

                start_slot = (cyc_widx - age_prev + (zupt_buf_size * 2)) % zupt_buf_size
                a_sum = 0.0
                mag_sum = exp_sum = lin_cnt = 0
                slot = start_slot
                for _ in range(n_cyc):
                    a_sum += cyc_proj[slot]
                    mb = cyc_mag[slot]
                    mag_sum += mb
                    exp_sum += cyc_exp[slot]
                    if mb >= lin_thresh_byte:
                        lin_cnt += 1
                    slot = (slot + 1) % zupt_buf_size
                a_mean = a_sum / n_cyc
                lin_frac = lin_cnt / n_cyc
                lin_ratio = (mag_sum / exp_sum) if exp_sum > 0 else 0.0

                v_cur = v_sum = 0.0
                slot = start_slot
                for _ in range(n_cyc):
                    v_cur += (cyc_proj[slot] - a_mean) * dt
                    v_sum += v_cur
                    slot = (slot + 1) % zupt_buf_size
                v_mean = v_sum / n_cyc

                v_cur = x_cur = x_min = x_max = vp_max = 0.0
                slot = start_slot
                for _ in range(n_cyc):
                    v_cur += (cyc_proj[slot] - a_mean) * dt
                    vz = v_cur - v_mean
                    if vz > vp_max:
                        vp_max = vz
                    x_cur += vz * dt
                    if x_cur < x_min:
                        x_min = x_cur
                    if x_cur > x_max:
                        x_max = x_cur
                    slot = (slot + 1) % zupt_buf_size
                l_p2p = x_max - x_min

                lin_ok = (lin_cnt >= 4 and lin_ratio >= zupt_min_lin_ratio) if is_harm else (lin_frac >= zupt_min_lin_frac and lin_ratio >= zupt_min_lin_ratio)
                if l_p2p < zupt_min_len or vp_max < zupt_min_vp or not lin_ok:
                    if consec <= 1:
                        prev_drive_start = drive_start
                        last_center = center
                    rejected_zupt += 1
                    return False

                if not is_outlier:
                    if (not is_harm) and outlier_run < 3:
                        outlier_run = 0
                    if ref_period <= 0.0 or outlier_run >= 3:
                        ref_period = period_s
                        outlier_run = 0
                    else:
                        ref_period += (period_s - ref_period) * 0.10

                has_first = True
                last_center = center
                prev_drive_start = drive_start
                consec += 1
                last_period = period_s

                period_buf[period_idx] = period_s
                period_idx = (period_idx + 1) % 3
                if period_count < 3:
                    period_count += 1
                p_med = period_s if period_count == 1 else ((period_buf[0] + period_buf[1]) * 0.5 if period_count == 2 else _median3_scalar(*period_buf))
                spm_cand = max(10.0, min(44.0, 60.0 / p_med))
                if consec == 2 or sm_spm <= 0.0:
                    sm_spm = max(10.0, min(44.0, 60.0 / period_s))
                else:
                    gap = abs(spm_cand - sm_spm)
                    a_s = 0.65 if consec <= 5 else (0.58 if gap > 1.45 else 0.38)
                    sm_spm = sm_spm * (1.0 - a_s) + spm_cand * a_s

                len_buf[len_idx] = l_p2p
                len_idx = (len_idx + 1) % 3
                if len_count < 3:
                    len_count += 1
                l_med = l_p2p if len_count == 1 else ((len_buf[0] + len_buf[1]) * 0.5 if len_count == 2 else _median3_scalar(*len_buf))
                if consec <= 2 or sm_len <= 0.0:
                    sm_len = l_med
                elif consec <= 5:
                    sm_len = 0.50 * l_med + 0.50 * sm_len
                else:
                    ema_l = 0.25 * l_med + 0.75 * sm_len
                    sm_len += max(-0.18, min(0.18, ema_l - sm_len))

                vp_buf[vp_idx] = vp_max
                vp_idx = (vp_idx + 1) % 3
                if vp_count < 3:
                    vp_count += 1
                vp_med = vp_max if vp_count == 1 else ((vp_buf[0] + vp_buf[1]) * 0.5 if vp_count == 2 else _median3_scalar(*vp_buf))
                if consec <= 2 or sm_vp <= 0.0:
                    sm_vp = vp_med
                elif consec <= 5:
                    sm_vp = 0.50 * vp_med + 0.50 * sm_vp
                else:
                    ema_v = 0.25 * vp_med + 0.75 * sm_vp
                    sm_vp += max(-0.45, min(0.45, ema_v - sm_vp))

                power_w = estimate_dynamic_power_from_zupt(sm_spm, sm_len, sm_vp, c)
                handle_m = float(np.clip(sm_len / zupt_len_ratio, min_handle_m, max_handle_m))
                strokes_z.append({
                    "t_s": float(t[idx]),
                    "spm": sm_spm,
                    "zupt_len_m": sm_len,
                    "zupt_len_raw_m": l_p2p,
                    "zupt_vpull_ms": sm_vp,
                    "lin_ratio": lin_ratio,
                    "handle_len_cm": handle_m * 100.0,
                    "power_w": power_w,
                    "impulse": eff_imp,
                    "drive_ms": drive_s * 1000.0,
                })
                return True

            if not in_drive:
                if a_sm >= start_th:
                    in_drive = True
                    drive_start = sample_counter
                    drive_samples = 1
                    raw_active = 1 if a_pull >= raw_act_th else 0
                    drive_impulse = a_sm * dt
                    drive_peak = a_sm
                    w0 = a_sm * a_sm
                    w_sample_sum = sample_counter * w0
                    w_sum = w0
                    below_end = 0
                    below_imp = 0.0
                elif has_first:
                    rec_samples += 1
                    rec_accel_sum += a_sm
            else:
                drive_samples += 1
                if a_pull >= raw_act_th:
                    raw_active += 1
                drive_impulse += a_sm * dt
                if a_sm > drive_peak:
                    drive_peak = a_sm
                end_th = max(1.15, drive_peak * 0.38)
                sprint_exit = drive_peak > 14.0 and drive_samples >= 10 and a_pull < (end_th * 0.85)
                if a_sm < end_th or sprint_exit:
                    below_end += 1
                    below_imp += a_sm * dt
                    if below_end >= end_hold_samples:
                        eff_s = max(1, drive_samples - below_end)
                        eff_i = drive_impulse - below_imp
                        if eff_i < 0.05:
                            eff_i = drive_impulse
                        ctr = (w_sample_sum / w_sum) if w_sum > 0 else (drive_start + eff_s * 0.5)
                        acc = _finalize_z(eff_s, eff_i, ctr)
                        in_drive = False
                        if acc:
                            rec_samples = below_end
                            rec_accel_sum = below_imp / dt
                        elif has_first:
                            rec_samples += drive_samples
                            rec_accel_sum += below_imp / dt
                else:
                    below_end = 0
                    below_imp = 0.0
                    w = a_sm * a_sm
                    w_sample_sum += sample_counter * w
                    w_sum += w
                    if drive_samples > max_drive_samples:
                        min_pk_fb = 2.30 if consec >= 3 else 3.00
                        fin_max = False
                        if drive_peak >= min_pk_fb and a_sm < drive_peak * 0.55:
                            ctr_fb = (w_sample_sum / w_sum) if w_sum > 0 else (drive_start + drive_samples * 0.5)
                            fin_max = _finalize_z(max_drive_samples, drive_impulse, ctr_fb)
                        in_drive = False
                        drive_samples = raw_active = 0
                        drive_impulse = drive_peak = w_sample_sum = w_sum = 0.0
                        if fin_max:
                            rec_samples = 1
                            rec_accel_sum = a_sm
                        else:
                            rec_samples = 0
                            rec_accel_sum = 0.0

        out_z: Dict[str, Any] = {
            "status": "ok",
            "mode": mode,
            "n_samples": int(len(t)),
            "duration_s": duration_s,
            "est_rate_hz": round(rate, 2),
            "strokes_detected": len(strokes_z),
            "rejected_zupt": rejected_zupt,
            "mean_spm": float(np.mean([s["spm"] for s in strokes_z])) if strokes_z else float("nan"),
            "mean_zupt_len_m": float(np.mean([s["zupt_len_m"] for s in strokes_z])) if strokes_z else float("nan"),
            "mean_handle_len_cm": float(np.mean([s["handle_len_cm"] for s in strokes_z])) if strokes_z else float("nan"),
            "mean_zupt_vpull_ms": float(np.mean([s["zupt_vpull_ms"] for s in strokes_z])) if strokes_z else float("nan"),
            "mean_lin_ratio": float(np.mean([s["lin_ratio"] for s in strokes_z])) if strokes_z else float("nan"),
            "mean_power_w": float(np.mean([s["power_w"] for s in strokes_z])) if strokes_z else 0.0,
            "mean_impulse": float(np.mean([s["impulse"] for s in strokes_z])) if strokes_z else float("nan"),
            "mean_drive_ms": float(np.mean([s["drive_ms"] for s in strokes_z])) if strokes_z else float("nan"),
        }
        if return_strokes:
            out_z["strokes"] = strokes_z
        return out_z

    mg_to_ms2 = 0.00980665
    w_mean = float(c.get("DRIVE_MEAN_ACCEL_WEIGHT", 0.55))
    min_aeff = float(c.get("MIN_DRIVE_ACCEL_MS2", 1.50))
    max_aeff = float(c.get("MAX_DRIVE_ACCEL_MS2", 18.00))
    drive_start_thresh = float(c.get("DRIVE_START_THRESH_MS2", 2.00))
    raw_active_thresh = float(c.get("RAW_ACTIVE_THRESH_INIT_MS2", 1.80))
    drive_end_thresh = float(c.get("DRIVE_END_THRESH_MS2", 1.15))
    drive_end_peak_frac = float(c.get("DRIVE_END_PEAK_FRAC", 0.38))
    drive_end_hold = max(1, int(c.get("DRIVE_END_HOLD_SAMPLES", 2)))
    min_drive_s = float(c.get("MIN_DRIVE_SEC", 0.24))
    max_drive_s = float(c.get("MAX_DRIVE_SEC", 1.80))
    min_drive_peak = float(c.get("MIN_DRIVE_PEAK_MS2", 3.00))
    min_drive_imp = float(c.get("MIN_DRIVE_IMPULSE_MS", 0.50))
    min_cycle_s = float(c.get("MIN_CYCLE_SEC", float(c.get("MIN_STROKE_INTERVAL_MS", 1650.0)) / 1000.0))
    max_cycle_s = float(c.get("MAX_CYCLE_SEC", 6.00))
    min_raw_act_s = float(c.get("MIN_RAW_ACTIVE_SEC", 0.16))

    gx, gy, gz = float(x[0]), float(y[0]), float(z[0])
    has_u = False
    ux, uy, uz = 0.0, 0.0, 0.0
    last_stroke_t = float(t[0])
    smooth_buf = [0.0] * 4
    smooth_idx = 0
    smooth_count = 0
    smooth_sum = 0.0

    in_drive = False
    drive_samples = 0
    raw_active = 0
    drive_start = 0
    drive_impulse = 0.0
    drive_peak = 0.0
    w_sample_sum = 0.0
    w_sum = 0.0
    below_end = 0
    below_imp = 0.0
    last_center = 0.0
    strokes: List[Dict[str, float]] = []

    for idx in range(len(t)):
        fx, fy, fz = float(x[idx]), float(y[idx]), float(z[idx])
        raw_mag = math.sqrt(fx * fx + fy * fy + fz * fz)
        mag_err = abs(raw_mag - 1000.0)
        tau_g = 0.65
        if in_drive or mag_err > 180.0:
            tau_g = 2.00
        elif mag_err <= 140.0 and raw_mag > 200.0:
            gn = math.sqrt(gx * gx + gy * gy + gz * gz)
            if gn > 200.0 and ((fx * gx + fy * gy + fz * gz) / (raw_mag * gn)) < 0.94:
                tau_g = 0.35
        alpha_g = min(0.45, dt / tau_g)
        gx += (fx - gx) * alpha_g
        gy += (fy - gy) * alpha_g
        gz += (fz - gz) * alpha_g

        dx = (fx - gx) * mg_to_ms2
        dy = (fy - gy) * mg_to_ms2
        dz = (fz - gz) * mg_to_ms2
        if mode == "horizontal_signed":
            gn = math.sqrt(gx * gx + gy * gy + gz * gz)
            if gn > 200.0:
                ghx, ghy, ghz = gx / gn, gy / gn, gz / gn
                d_dot_g = dx * ghx + dy * ghy + dz * ghz
                hx = dx - d_dot_g * ghx
                hy = dy - d_dot_g * ghy
                hz = dz - d_dot_g * ghz
            else:
                ghx, ghy, ghz = 0.0, 0.0, 0.0
                hx, hy, hz = dx, dy, dz
            h_norm = math.sqrt(hx * hx + hy * hy + hz * hz)
            if h_norm >= 2.20:
                if not has_u:
                    ux, uy, uz = hx / h_norm, hy / h_norm, hz / h_norm
                    has_u = True
                else:
                    proj = hx * ux + hy * uy + hz * uz
                    if proj < -2.20 and (float(t[idx]) - last_stroke_t) >= 3.0:
                        ux, uy, uz = -ux, -uy, -uz
                        proj = -proj
                    if proj > 0.0:
                        nhx, nhy, nhz = hx / h_norm, hy / h_norm, hz / h_norm
                        ux = 0.92 * ux + 0.08 * nhx
                        uy = 0.92 * uy + 0.08 * nhy
                        uz = 0.92 * uz + 0.08 * nhz
                        if gn > 200.0:
                            u_dot_g = ux * ghx + uy * ghy + uz * ghz
                            ux -= u_dot_g * ghx
                            uy -= u_dot_g * ghy
                            uz -= u_dot_g * ghz
                        un = math.sqrt(ux * ux + uy * uy + uz * uz)
                        if un > 1e-6:
                            ux /= un
                            uy /= un
                            uz /= un
                        else:
                            has_u = False
            dyn = max(0.0, hx * ux + hy * uy + hz * uz) if has_u else h_norm
        else:
            dyn = math.sqrt(dx * dx + dy * dy + dz * dz)

        smooth_sum -= smooth_buf[smooth_idx]
        smooth_buf[smooth_idx] = dyn
        smooth_sum += dyn
        smooth_idx = (smooth_idx + 1) % 4
        if smooth_count < 4:
            smooth_count += 1
        a_sm = smooth_sum / float(smooth_count)

        if not in_drive:
            if a_sm >= drive_start_thresh:
                in_drive = True
                drive_start = idx + 1
                drive_samples = 1
                raw_active = 1 if dyn >= raw_active_thresh else 0
                drive_impulse = a_sm * dt
                drive_peak = a_sm
                w0 = a_sm * a_sm
                w_sample_sum = float(idx + 1) * w0
                w_sum = w0
                below_end = 0
                below_imp = 0.0
        else:
            drive_samples += 1
            if dyn >= raw_active_thresh:
                raw_active += 1
            drive_impulse += a_sm * dt
            if a_sm > drive_peak:
                drive_peak = a_sm
            end_thresh = max(drive_end_thresh, drive_peak * drive_end_peak_frac)
            if a_sm < end_thresh:
                below_end += 1
                below_imp += a_sm * dt
                if below_end >= drive_end_hold:
                    eff_samples = max(1, drive_samples - below_end)
                    eff_imp = drive_impulse - below_imp
                    if eff_imp < 0.05:
                        eff_imp = drive_impulse
                    drive_s = eff_samples * dt
                    raw_act_s = raw_active * dt
                    center = (w_sample_sum / w_sum) if w_sum > 0 else (drive_start + eff_samples * 0.5)
                    if min_drive_s <= drive_s <= max_drive_s and raw_act_s >= min_raw_act_s and drive_peak >= min_drive_peak and eff_imp >= min_drive_imp:
                        cycle_s = ((center - last_center) / rate) if last_center > 0 else 0.0
                        if last_center == 0.0 or cycle_s >= min_cycle_s:
                            mean_acc = eff_imp / drive_s
                            aeff_val = float(np.clip(w_mean * mean_acc + (1.0 - w_mean) * drive_peak, min_aeff, max_aeff))
                            gn = math.sqrt(gx * gx + gy * gy + gz * gz)
                            tilt_deg = math.degrees(math.acos(max(-1.0, min(1.0, gz / gn)))) if gn > 200.0 else 0.0
                            spm_val = (60.0 / cycle_s) if (min_cycle_s <= cycle_s <= max_cycle_s) else float("nan")
                            strokes.append({
                                "t_s": float(t[idx]),
                                "spm": spm_val,
                                "aeff": aeff_val,
                                "impulse": eff_imp,
                                "peak": drive_peak,
                                "drive_ms": drive_s * 1000.0,
                                "tilt_deg": tilt_deg,
                            })
                            last_center = center
                            last_stroke_t = float(t[idx])
                    in_drive = False
            else:
                below_end = 0
                below_imp = 0.0
                w = a_sm * a_sm
                w_sample_sum += float(idx + 1) * w
                w_sum += w
                if drive_samples > int(1.80 * rate + 0.5):
                    in_drive = False

    spms = [s["spm"] for s in strokes if np.isfinite(s["spm"])]
    return {
        "status": "ok",
        "mode": mode,
        "n_samples": int(len(t)),
        "duration_s": duration_s,
        "est_rate_hz": round(rate, 2),
        "strokes_detected": len(strokes),
        "mean_spm": float(np.mean(spms)) if spms else float("nan"),
        "mean_aeff": float(np.mean([s["aeff"] for s in strokes])) if strokes else float("nan"),
        "mean_impulse": float(np.mean([s["impulse"] for s in strokes])) if strokes else float("nan"),
        "mean_drive_ms": float(np.mean([s["drive_ms"] for s in strokes])) if strokes else float("nan"),
        "mean_tilt_deg": float(np.mean([s["tilt_deg"] for s in strokes])) if strokes else float("nan"),
    }


# =============================================================================
# Étape 2 : Synchronisation temporelle (grille 1 Hz + corrélation croisée)
# =============================================================================
def _resample_to_1hz(df: pd.DataFrame, grid: pd.DatetimeIndex, t0: pd.Timestamp) -> pd.DataFrame:
    t_grid = (grid - t0).total_seconds().to_numpy()
    t_src = (df["timestamp"] - t0).dt.total_seconds().to_numpy()
    res = pd.DataFrame(index=grid)
    for col in df.columns:
        if col == "timestamp":
            continue
        vals = df[col].to_numpy(dtype=float)
        valid = np.isfinite(vals)
        if valid.sum() < 2:
            res[col] = np.nan
            continue
        res[col] = np.interp(t_grid, t_src[valid], vals[valid])
    return res


def _prepare_alignment_frames(
    sr_df: pd.DataFrame,
    gm_df: pd.DataFrame,
    align_mode: str = "auto",
    min_utc_overlap_s: float = 30.0,
) -> Tuple[pd.DataFrame, pd.DataFrame, Dict[str, Any]]:
    """
    Prépare les DataFrames SmartRow et Garmin selon le mode d'alignement :
    - 'utc' : utilise les horodatages UTC bruts (erreur si aucun recouvrement).
    - 'relative' : recale le début de Garmin sur le début de SmartRow (t_rel = 0).
    - 'auto' : 'utc' si le recouvrement UTC >= min_utc_overlap_s, sinon bascule en 'relative'.
    """
    if align_mode not in ("auto", "utc", "relative"):
        raise ValueError(f"Mode d'alignement invalide : {align_mode}")

    sr_start, sr_end = sr_df["timestamp"].iloc[0], sr_df["timestamp"].iloc[-1]
    gm_start, gm_end = gm_df["timestamp"].iloc[0], gm_df["timestamp"].iloc[-1]
    start_offset_s = float((gm_start - sr_start).total_seconds())
    utc_overlap_s = float((min(sr_end, gm_end) - max(sr_start, gm_start)).total_seconds())

    if align_mode == "utc":
        if utc_overlap_s <= 0:
            raise ValueError(
                "Aucun recouvrement temporel UTC entre SmartRow et Garmin "
                "(utilisez --align-mode relative ou auto)."
            )
        return sr_df, gm_df, {
            "align_mode_requested": align_mode,
            "align_mode_used": "utc",
            "utc_overlap_s": utc_overlap_s,
            "relative_shift_s": 0.0,
            "start_offset_gm_minus_sr_s": start_offset_s,
        }

    use_relative = align_mode == "relative" or utc_overlap_s < min_utc_overlap_s
    if use_relative:
        gm_rel = gm_df.copy()
        gm_rel["timestamp"] = gm_rel["timestamp"] - pd.to_timedelta(start_offset_s, unit="s")
        return sr_df, gm_rel, {
            "align_mode_requested": align_mode,
            "align_mode_used": "relative",
            "utc_overlap_s": max(0.0, utc_overlap_s),
            "relative_shift_s": start_offset_s,
            "start_offset_gm_minus_sr_s": start_offset_s,
        }

    return sr_df, gm_df, {
        "align_mode_requested": align_mode,
        "align_mode_used": "utc",
        "utc_overlap_s": utc_overlap_s,
        "relative_shift_s": 0.0,
        "start_offset_gm_minus_sr_s": start_offset_s,
    }


def estimate_optimal_lag(
    sr_df: pd.DataFrame,
    gm_df: pd.DataFrame,
    max_lag_s: int = 30,
    warmup_skip_s: int = 20,
    align_mode: str = "auto",
    min_corr_for_lag: float = 0.30,
) -> Dict[str, Any]:
    """
    Calcule le décalage optimal lag_s tel que gm(t + lag_s) s'aligne au mieux avec sr(t)
    par corrélation croisée normalisée (Pearson r) sur la cadence (fallback: puissance).
    Un lag > 0 signifie que la série Garmin est en retard par rapport à SmartRow.
    Si la corrélation maximale reste inférieure à min_corr_for_lag, recommended_lag_s vaut 0
    afin de ne pas appliquer un décalage aléatoire bruité.
    """
    sr_prep, gm_prep, align_meta = _prepare_alignment_frames(sr_df, gm_df, align_mode=align_mode)

    t0 = max(sr_prep["timestamp"].iloc[0], gm_prep["timestamp"].iloc[0])
    t1 = min(sr_prep["timestamp"].iloc[-1], gm_prep["timestamp"].iloc[-1])
    if t1 <= t0:
        raise ValueError("Aucun recouvrement temporel entre SmartRow et Garmin.")

    metric = "spm" if ("spm" in sr_prep and "spm" in gm_prep) else "power_w"

    # Ignorer les zéros parasites (dropouts capteur / initialisation) lors de l'estimation du lag
    sr_for_corr = sr_prep.copy()
    gm_for_corr = gm_prep.copy()
    if metric in sr_for_corr:
        sr_for_corr.loc[sr_for_corr[metric] <= 0, metric] = np.nan
    if metric in gm_for_corr:
        gm_for_corr.loc[gm_for_corr[metric] <= 0, metric] = np.nan

    grid = pd.date_range(t0, t1, freq="1s", tz="UTC")
    sr_1hz = _resample_to_1hz(sr_for_corr, grid, t0)
    gm_1hz = _resample_to_1hz(gm_for_corr, grid, t0)

    a = sr_1hz[metric].to_numpy(dtype=float)
    b = gm_1hz[metric].to_numpy(dtype=float)

    start_idx = warmup_skip_s if len(a) > (warmup_skip_s + 2 * max_lag_s + 20) else 0
    a_seg = a[start_idx:]
    b_seg = b[start_idx:]

    def _corr_at_lag(x: np.ndarray, y: np.ndarray, lag: int) -> float:
        if lag > 0:
            xs, ys = x[:-lag], y[lag:]
        elif lag < 0:
            xs, ys = x[-lag:], y[:lag]
        else:
            xs, ys = x, y
        mask = np.isfinite(xs) & np.isfinite(ys)
        if mask.sum() < 10 or np.std(xs[mask]) < 1e-9 or np.std(ys[mask]) < 1e-9:
            return float("nan")
        return float(pearsonr(xs[mask], ys[mask])[0])

    r_zero_full = _corr_at_lag(a, b, 0)
    r_zero_steady = _corr_at_lag(a_seg, b_seg, 0)

    best_lag = 0
    best_r = float("nan")
    lag_profile: List[Tuple[int, float]] = []
    for lag in range(-max_lag_s, max_lag_s + 1):
        r = _corr_at_lag(a_seg, b_seg, lag)
        lag_profile.append((lag, r))
        if np.isfinite(r) and (not np.isfinite(best_r) or r > best_r):
            best_r = r
            best_lag = lag

    lag_rejected = (not np.isfinite(best_r)) or (best_r < min_corr_for_lag)
    recommended_lag = 0 if lag_rejected else int(best_lag)

    return {
        **align_meta,
        "metric_used": metric,
        "raw_overlap_start": t0.isoformat(),
        "raw_overlap_end": t1.isoformat(),
        "raw_overlap_s": float((t1 - t0).total_seconds()),
        "r_at_lag0_full": r_zero_full,
        "r_at_lag0_steady": r_zero_steady,
        "best_lag_s": int(best_lag),
        "recommended_lag_s": int(recommended_lag),
        "min_corr_for_lag": float(min_corr_for_lag),
        "lag_rejected_low_corr": bool(lag_rejected),
        "r_at_best_lag_steady": float(best_r),
        "r_at_best_lag_full": _corr_at_lag(a, b, best_lag),
    }


def align_series(
    sr_df: pd.DataFrame,
    gm_df: pd.DataFrame,
    lag_s: int = 0,
    align_mode: str = "auto",
) -> pd.DataFrame:
    """
    Aligne SmartRow et Garmin sur une grille commune 1 Hz après application
    du mode d'alignement (UTC ou relatif) et du décalage lag_s (gm_ts_aligned = gm_ts - lag_s).
    """
    sr_prep, gm_prep, _ = _prepare_alignment_frames(sr_df, gm_df, align_mode=align_mode)
    gm_shifted = gm_prep.copy()
    if lag_s != 0:
        gm_shifted["timestamp"] = gm_shifted["timestamp"] - pd.to_timedelta(lag_s, unit="s")

    # Exclure le coup 1 SmartRow s'il a une puissance/allure nulle (initialisation poulie)
    sr_clean = sr_prep.copy()
    if "power_w" in sr_clean.columns:
        cols_to_nan = [c for c in ("power_w", "pace_s") if c in sr_clean.columns]
        if cols_to_nan:
            sr_clean.loc[sr_clean["power_w"] <= 0, cols_to_nan] = np.nan

    t0 = max(sr_clean["timestamp"].iloc[0], gm_shifted["timestamp"].iloc[0])
    t1 = min(sr_clean["timestamp"].iloc[-1], gm_shifted["timestamp"].iloc[-1])
    if t1 <= t0:
        raise ValueError("Aucun recouvrement temporel après application du décalage.")

    grid = pd.date_range(t0, t1, freq="1s", tz="UTC")
    sr_1hz = _resample_to_1hz(sr_clean, grid, t0).add_prefix("sr_")
    gm_1hz = _resample_to_1hz(gm_shifted, grid, t0).add_prefix("gm_")

    aligned = pd.concat([sr_1hz, gm_1hz], axis=1)
    aligned["t_s"] = (grid - t0).total_seconds().astype(float)

    # Recalage (tare) des grandeurs cumulées à t = 0 pour mesurer la dérive pure
    for col in ("distance_m", "stroke_count"):
        if f"sr_{col}" in aligned and f"gm_{col}" in aligned:
            aligned[f"sr_{col}_tared"] = aligned[f"sr_{col}"] - aligned[f"sr_{col}"].iloc[0]
            aligned[f"gm_{col}_tared"] = aligned[f"gm_{col}"] - aligned[f"gm_{col}"].iloc[0]

    return aligned


# =============================================================================
# Étape 3 : Calculs statistiques comparatifs
# =============================================================================
def compute_pair_stats(sr_vals: np.ndarray, gm_vals: np.ndarray, ignore_zeros: bool = True) -> Optional[Dict[str, float]]:
    mask = np.isfinite(sr_vals) & np.isfinite(gm_vals)
    if ignore_zeros:
        mask = mask & (sr_vals > 0) & (gm_vals > 0)
    n = int(mask.sum())
    if n < 3:
        return None

    y_true = sr_vals[mask]
    y_pred = gm_vals[mask]
    err = y_pred - y_true

    bias = float(np.mean(err))
    mae = float(np.mean(np.abs(err)))
    rmse = float(np.sqrt(np.mean(err ** 2)))
    sr_mean = float(np.mean(y_true))
    gm_mean = float(np.mean(y_pred))
    rel_err_mean_pct = float((mae / abs(sr_mean)) * 100.0) if abs(sr_mean) > 1e-9 else float("nan")
    bias_pct = float((bias / abs(sr_mean)) * 100.0) if abs(sr_mean) > 1e-9 else float("nan")
    nz = np.abs(y_true) > 1e-9
    mape_pct = float(np.mean(np.abs(err[nz] / y_true[nz])) * 100.0) if nz.any() else float("nan")

    if np.std(y_true) > 1e-9 and np.std(y_pred) > 1e-9:
        r = float(pearsonr(y_true, y_pred)[0])
        r2_lin = r * r
    else:
        r = float("nan")
        r2_lin = float("nan")

    ss_res = float(np.sum(err ** 2))
    ss_tot = float(np.sum((y_true - sr_mean) ** 2))
    r2_ns = float(1.0 - ss_res / ss_tot) if ss_tot > 1e-9 else float("nan")

    return {
        "n": n,
        "sr_mean": sr_mean,
        "gm_mean": gm_mean,
        "sr_median": float(np.median(y_true)),
        "gm_median": float(np.median(y_pred)),
        "bias": bias,
        "bias_pct": bias_pct,
        "mae": mae,
        "rmse": rmse,
        "rel_err_pct": rel_err_mean_pct,
        "mape_pct": mape_pct,
        "pearson_r": r,
        "r2_linear": r2_lin,
        "r2_ns": r2_ns,
    }


def compute_all_metrics(aligned: pd.DataFrame) -> Dict[str, Any]:
    global_stats: Dict[str, Any] = {}
    for key, label, unit, is_cum in CANONICAL_METRICS:
        sr_col = f"sr_{key}_tared" if (is_cum and f"sr_{key}_tared" in aligned) else f"sr_{key}"
        gm_col = f"gm_{key}_tared" if (is_cum and f"gm_{key}_tared" in aligned) else f"gm_{key}"
        if sr_col not in aligned or gm_col not in aligned:
            global_stats[key] = {"label": label, "unit": unit, "status": "absent"}
            continue
        gm_non_zero = (aligned[gm_col].dropna().abs() > 0).any()
        sr_non_zero = (aligned[sr_col].dropna().abs() > 0).any()
        if not gm_non_zero or not sr_non_zero:
            global_stats[key] = {
                "label": label,
                "unit": unit,
                "status": "zero_only_on_one_source",
                "sr_mean": float(aligned[sr_col].dropna().mean()) if sr_non_zero else 0.0,
                "gm_mean": float(aligned[gm_col].dropna().mean()) if gm_non_zero else 0.0,
            }
            continue
        stats = compute_pair_stats(
            aligned[sr_col].to_numpy(dtype=float),
            aligned[gm_col].to_numpy(dtype=float),
            ignore_zeros=not is_cum,
        )
        if stats is None:
            global_stats[key] = {"label": label, "unit": unit, "status": "insufficient_data"}
        else:
            stats["label"] = label
            stats["unit"] = unit
            stats["status"] = "ok"
            global_stats[key] = stats

    # Dérive cumulée (distance et coups) aux jalons 25%, 50%, 75%, 100%
    drift: Dict[str, Any] = {}
    dur_min = aligned["t_s"].iloc[-1] / 60.0 if len(aligned) > 1 else np.nan
    for key in ("distance_m", "stroke_count"):
        sr_c, gm_c = f"sr_{key}_tared", f"gm_{key}_tared"
        if sr_c in aligned and gm_c in aligned:
            milestones = []
            n = len(aligned)
            for frac in (0.25, 0.50, 0.75, 1.00):
                idx = min(n - 1, max(0, int(round((n - 1) * frac))))
                t_s = float(aligned["t_s"].iloc[idx])
                sr_v = float(aligned[sr_c].iloc[idx])
                gm_v = float(aligned[gm_c].iloc[idx])
                err_v = gm_v - sr_v
                rel_v = (err_v / sr_v * 100.0) if sr_v > 0 else float("nan")
                milestones.append({
                    "pct": int(frac * 100),
                    "t_s": t_s,
                    "sr": sr_v,
                    "gm": gm_v,
                    "diff": err_v,
                    "diff_pct": rel_v,
                })
            final_diff = milestones[-1]["diff"]
            drift[key] = {
                "milestones": milestones,
                "final_diff": final_diff,
                "final_diff_pct": milestones[-1]["diff_pct"],
                "drift_per_min": float(final_diff / dur_min) if dur_min > 0 else float("nan"),
            }

    # Analyse par plages de cadence (<20, 20-26, >26 SPM selon vérité terrain SmartRow)
    bands: Dict[str, Any] = {}
    if "sr_spm" in aligned:
        band_defs = [
            ("<20 SPM", aligned["sr_spm"] < 20.0),
            ("20-26 SPM", (aligned["sr_spm"] >= 20.0) & (aligned["sr_spm"] <= 26.0)),
            (">26 SPM", aligned["sr_spm"] > 26.0),
        ]
        for bname, bmask in band_defs:
            sub = aligned[bmask]
            entry: Dict[str, Any] = {"n_sec": int(len(sub))}
            if len(sub) >= 3:
                for key in ("spm", "power_w", "pace_s", "peak_force_n", "stroke_work_j", "stroke_length_cm"):
                    if f"sr_{key}" in sub and f"gm_{key}" in sub:
                        st = compute_pair_stats(
                            sub[f"sr_{key}"].to_numpy(dtype=float),
                            sub[f"gm_{key}"].to_numpy(dtype=float),
                            ignore_zeros=True,
                        )
                        if st:
                            entry[key] = st
            bands[bname] = entry

    # Analyse par quartiles temporels (Q1..Q4) pour détecter les dérives non stationnaires
    quartiles: Dict[str, Any] = {}
    n = len(aligned)
    for q in range(4):
        i0 = int(n * q / 4)
        i1 = int(n * (q + 1) / 4)
        sub = aligned.iloc[i0:i1]
        q_entry: Dict[str, Any] = {
            "t_start_s": float(sub["t_s"].iloc[0]),
            "t_end_s": float(sub["t_s"].iloc[-1]),
            "n_sec": int(len(sub)),
        }
        for key in ("spm", "power_w", "pace_s", "peak_force_n", "stroke_work_j", "stroke_length_cm"):
            if f"sr_{key}" in sub and f"gm_{key}" in sub:
                st = compute_pair_stats(
                    sub[f"sr_{key}"].to_numpy(dtype=float),
                    sub[f"gm_{key}"].to_numpy(dtype=float),
                    ignore_zeros=True,
                )
                if st:
                    q_entry[key] = st
        quartiles[f"Q{q + 1}"] = q_entry

    return {
        "global": global_stats,
        "drift": drift,
        "cadence_bands": bands,
        "time_quartiles": quartiles,
    }


# =============================================================================
# Étape 4 : Reconstruction de a_eff, simulation et recalibration FTMS
# =============================================================================
def reconstruct_aeff_detailed(
    aligned: pd.DataFrame,
    algo: Optional[Dict[str, float]] = None,
) -> Tuple[np.ndarray, Dict[str, Any]]:
    """
    Reconstruit la trajectoire d'intensité cinétique au poignet a_eff(t) en inversant
    l'équation de WristRowerEstimator.estimateDynamicPowerFromIntensity :
        P = ERG_DRAG_CONST * POWER_CALIBRATION_FACTOR
            * (CAL_REF_BOAT_SPEED_MS * (spm/CAL_REF_SPM)^CAL_SPM_EXP * (aEff/CAL_REF_ACCEL_MS2)^CAL_ACCEL_EXP)^3

    Si garmin.fit provient d'une version antérieure du firmware (gain différent entraînant
    une saturation > 40% aux bornes [MIN_DRIVE_ACCEL_MS2, MAX_DRIVE_ACCEL_MS2]), recentre
    automatiquement le résidu de puissance sur sa médiane pour préserver les variations
    cinétiques relatives sans écrêtage.
    """
    c = algo if algo is not None else CURRENT_ALGO
    spm_raw = aligned["gm_spm"].to_numpy(dtype=float)
    pwr_raw = aligned["gm_power_w"].to_numpy(dtype=float)

    spm = np.clip(np.where(np.isfinite(spm_raw), spm_raw, c["CAL_REF_SPM"]), c["MIN_SPM"], c["MAX_SPM"])
    power = np.clip(np.where(np.isfinite(pwr_raw) & (pwr_raw > 0), pwr_raw, 1.0), 1.0, c["MAX_WATTS"])

    base_p = (
        c["ERG_DRAG_CONST"]
        * c["POWER_CALIBRATION_FACTOR"]
        * (c["CAL_REF_BOAT_SPEED_MS"] ** 3)
        * ((spm / c["CAL_REF_SPM"]) ** (3.0 * c["CAL_SPM_EXP"]))
    )
    ratio = np.clip(power / np.maximum(base_p, 1e-6), 0.05, 20.0)
    eff_exp = max(float(c.get("CAL_ACCEL_EXP", 0.06)), 0.06)
    min_a = float(c.get("MIN_DRIVE_ACCEL_MS2", 1.50))
    max_a = float(c.get("MAX_DRIVE_ACCEL_MS2", 18.00))

    aeff_direct = c["CAL_REF_ACCEL_MS2"] * (ratio ** (1.0 / (3.0 * eff_exp)))
    active = np.isfinite(spm_raw) & (spm_raw >= c["MIN_SPM"]) & np.isfinite(pwr_raw) & (pwr_raw > 0)
    if active.sum() >= 5:
        sat_frac = float(np.mean((aeff_direct[active] >= max_a) | (aeff_direct[active] <= min_a)))
    else:
        sat_frac = 0.0

    recentered = False
    if sat_frac > 0.40 and active.sum() >= 5:
        # garmin.fit issu d'un gain/version différent : préserver la dynamique relative sans saturer
        med_ratio = float(np.median(ratio[active]))
        rel_ratio = np.clip(ratio / max(med_ratio, 1e-6), 0.25, 4.0)
        aeff = c["CAL_REF_ACCEL_MS2"] * (rel_ratio ** (1.0 / (3.0 * max(eff_exp, 0.15))))
        recentered = True
    else:
        aeff = aeff_direct

    aeff = np.clip(aeff, min_a, max_a)
    info = {
        "recentered_for_firmware_mismatch": recentered,
        "direct_saturation_pct": sat_frac * 100.0,
        "eff_accel_exp_used": eff_exp,
    }
    return aeff, info


def reconstruct_aeff(
    aligned: pd.DataFrame,
    algo: Optional[Dict[str, float]] = None,
) -> np.ndarray:
    """Wrapper rétro-compatible retournant uniquement la série a_eff(t)."""
    aeff, _ = reconstruct_aeff_detailed(aligned, algo=algo)
    return aeff


def _compute_rowerrace_loss(
    sr_power: np.ndarray,
    sr_pace: np.ndarray,
    sr_final_dist: float,
    sim_watts: np.ndarray,
    sim_pace: np.ndarray,
    sim_final_dist: float,
) -> Dict[str, float]:
    """
    Fonction de coût composite pour la recalibration FTMS destinée aux courses rowerrace.com :
      - RMSE normalisée sur la puissance instantanée (W)
      - MAE normalisée sur l'allure (/500m)
      - Pénalité forte sur l'erreur de distance finale (arrivée de course)
      - Pénalité sur le biais moyen de puissance (cohérence globale)
    """
    p_mask = np.isfinite(sr_power) & (sr_power > 0) & np.isfinite(sim_watts) & (sim_watts > 0)
    if p_mask.sum() < 3:
        return {"total_loss": 1e6, "power_rmse_norm": 1e3, "pace_mae_norm": 1e3, "dist_err_norm": 1e3, "power_bias_norm": 1e3}

    err_p = sim_watts[p_mask] - sr_power[p_mask]
    sr_p_mean = float(np.mean(sr_power[p_mask]))
    p_rmse = float(np.sqrt(np.mean(err_p ** 2)))
    p_bias = float(np.mean(err_p))

    pace_mask = np.isfinite(sr_pace) & (sr_pace > 0) & np.isfinite(sim_pace) & (sim_pace > 0)
    if pace_mask.sum() >= 3:
        sr_pace_mean = float(np.mean(sr_pace[pace_mask]))
        pace_mae = float(np.mean(np.abs(sim_pace[pace_mask] - sr_pace[pace_mask])))
        pace_mae_norm = pace_mae / max(sr_pace_mean, 1.0)
    else:
        pace_mae_norm = 0.0

    p_rmse_norm = p_rmse / max(sr_p_mean, 1.0)
    p_bias_norm = abs(p_bias) / max(sr_p_mean, 1.0)
    dist_err_norm = abs(sim_final_dist - sr_final_dist) / max(sr_final_dist, 1.0) if sr_final_dist > 0 else 0.0

    total_loss = (
        1.00 * p_rmse_norm
        + 1.00 * pace_mae_norm
        + 2.50 * dist_err_norm
        + 1.50 * p_bias_norm
    )
    return {
        "total_loss": float(total_loss),
        "power_rmse_norm": float(p_rmse_norm),
        "pace_mae_norm": float(pace_mae_norm),
        "dist_err_norm": float(dist_err_norm),
        "power_bias_norm": float(p_bias_norm),
    }


def _extract_effective_spm(
    aligned: pd.DataFrame,
    algo: Dict[str, float],
) -> Tuple[np.ndarray, np.ndarray]:
    """
    Extrait la cadence effective (SPM) et le masque d'activité réelle sur la grille 1 Hz.
    Préfère gm_wrist_spm (précision 0.1 SPM issu de wrist_spm_x10) lorsqu'il est présent,
    sinon utilise gm_spm. Propage la dernière cadence valide sur les dropouts isolés à 0
    tout en gardant 0 W lors des vrais arrêts.
    """
    min_spm = float(algo["MIN_SPM"])
    max_spm = float(algo["MAX_SPM"])

    if "gm_wrist_spm" in aligned.columns and int((aligned["gm_wrist_spm"] >= min_spm).sum()) >= 5:
        spm_series = pd.Series(aligned["gm_wrist_spm"].to_numpy(dtype=float))
    else:
        spm_series = pd.Series(aligned["gm_spm"].to_numpy(dtype=float))

    pwr_raw = aligned["gm_power_w"].to_numpy(dtype=float) if "gm_power_w" in aligned else np.zeros(len(aligned))
    if "gm_distance_m_tared" in aligned:
        dist_delta = np.diff(aligned["gm_distance_m_tared"].to_numpy(dtype=float), prepend=aligned["gm_distance_m_tared"].iloc[0])
    elif "gm_distance_m" in aligned:
        dist_delta = np.diff(aligned["gm_distance_m"].to_numpy(dtype=float), prepend=aligned["gm_distance_m"].iloc[0])
    else:
        dist_delta = np.zeros(len(aligned))

    valid_spm = spm_series.where(np.isfinite(spm_series) & (spm_series >= min_spm))
    active_mask = (
        (np.isfinite(spm_series.to_numpy()) & (spm_series.to_numpy() >= min_spm))
        | (np.isfinite(pwr_raw) & (pwr_raw > 0))
        | (np.isfinite(dist_delta) & (dist_delta > 0.1))
    )
    filled_spm = valid_spm.ffill().bfill().fillna(float(algo["CAL_REF_SPM"])).to_numpy(dtype=float)
    spm_eff = np.clip(filled_spm, min_spm, max_spm)
    return spm_eff, active_mask


def _extract_direct_or_reconstructed_aeff(
    aligned: pd.DataFrame,
    algo: Dict[str, float],
) -> Tuple[np.ndarray, Dict[str, Any]]:
    """
    Utilise directement le capteur réel gm_wrist_aeff s'il est présent dans la trace FIT,
    sinon retombe sur reconstruct_aeff_detailed() par inversion de gm_power_w.
    """
    if "gm_wrist_aeff" in aligned.columns:
        raw = aligned["gm_wrist_aeff"].to_numpy(dtype=float)
        valid = np.isfinite(raw) & (raw > 0)
        if int(valid.sum()) >= 5:
            med = float(np.median(raw[valid]))
            s = pd.Series(np.where(valid, raw, np.nan)).ffill().bfill().fillna(med)
            aeff = np.clip(s.to_numpy(dtype=float), float(algo["MIN_DRIVE_ACCEL_MS2"]), float(algo["MAX_DRIVE_ACCEL_MS2"]))
            return aeff, {
                "aeff_source": "direct_wrist_sensor",
                "recentered_for_firmware_mismatch": False,
                "direct_saturation_pct": 0.0,
            }
    aeff, info = reconstruct_aeff_detailed(aligned, algo=algo)
    info["aeff_source"] = "reconstructed_from_power"
    return aeff, info


def _has_drive_components(aligned: pd.DataFrame) -> bool:
    req = ("gm_wrist_drive_impulse", "gm_wrist_drive_peak", "gm_wrist_drive_ms")
    if not all(col in aligned.columns for col in req):
        return False
    imp = aligned["gm_wrist_drive_impulse"].to_numpy(dtype=float)
    pk = aligned["gm_wrist_drive_peak"].to_numpy(dtype=float)
    ms = aligned["gm_wrist_drive_ms"].to_numpy(dtype=float)
    valid = np.isfinite(imp) & (imp > 0) & np.isfinite(pk) & (pk > 0) & np.isfinite(ms) & (ms > 0)
    return int(valid.sum()) >= 10


def _compute_aeff_from_components(
    aligned: pd.DataFrame,
    w_mean: float,
    algo: Dict[str, float],
) -> np.ndarray:
    imp = aligned["gm_wrist_drive_impulse"].to_numpy(dtype=float)
    pk = aligned["gm_wrist_drive_peak"].to_numpy(dtype=float)
    drive_s = aligned["gm_wrist_drive_ms"].to_numpy(dtype=float) / 1000.0
    valid = np.isfinite(imp) & (imp > 0) & np.isfinite(pk) & (pk > 0) & np.isfinite(drive_s) & (drive_s > 0.05)
    mean_acc = np.where(valid, imp / np.maximum(drive_s, 0.05), np.nan)
    aeff_raw = np.where(valid, w_mean * mean_acc + (1.0 - w_mean) * pk, np.nan)
    med = float(np.nanmedian(aeff_raw)) if np.isfinite(aeff_raw).any() else float(algo["CAL_REF_ACCEL_MS2"])
    aeff_fill = pd.Series(aeff_raw).ffill().bfill().fillna(med).to_numpy(dtype=float)
    return np.clip(aeff_fill, float(algo["MIN_DRIVE_ACCEL_MS2"]), float(algo["MAX_DRIVE_ACCEL_MS2"]))


def _compute_sensor_correlations(
    aligned: pd.DataFrame,
    mask: np.ndarray,
) -> Dict[str, Dict[str, float]]:
    """
    Calcule la matrice de corrélation (Pearson r) entre chaque signal capteur poignet
    et la vraie puissance SmartRow sr_power_w.
    """
    sr_p = aligned["sr_power_w"].to_numpy(dtype=float)
    sensors: Dict[str, np.ndarray] = {}
    for col, label in [
        ("gm_wrist_spm", "wrist_spm"),
        ("gm_wrist_aeff", "wrist_aeff"),
        ("gm_wrist_drive_impulse", "wrist_drive_impulse"),
        ("gm_wrist_drive_peak", "wrist_drive_peak"),
        ("gm_wrist_drive_ms", "wrist_drive_ms"),
        ("gm_wrist_tilt_deg", "wrist_tilt_deg"),
        ("gm_heart_rate_bpm", "heart_rate_bpm"),
    ]:
        if col in aligned.columns:
            sensors[label] = aligned[col].to_numpy(dtype=float)
    if "gm_wrist_drive_impulse" in aligned.columns and "gm_wrist_drive_ms" in aligned.columns:
        imp = aligned["gm_wrist_drive_impulse"].to_numpy(dtype=float)
        ds = aligned["gm_wrist_drive_ms"].to_numpy(dtype=float) / 1000.0
        sensors["wrist_mean_accel"] = np.where((ds > 0.05) & (imp > 0), imp / np.maximum(ds, 0.05), np.nan)

    out: Dict[str, Dict[str, float]] = {}
    for name, arr in sensors.items():
        m = mask & np.isfinite(arr) & (arr > 0 if name != "wrist_tilt_deg" else np.isfinite(arr))
        if int(m.sum()) < 5:
            continue
        x, y = arr[m], sr_p[m]
        r_val = float(pearsonr(x, y)[0]) if (np.std(x) > 1e-9 and np.std(y) > 1e-9) else float("nan")
        out[name] = {
            "r_vs_sr_power": r_val,
            "mean": float(np.mean(x)),
            "std": float(np.std(x)),
            "n": int(m.sum()),
        }
    return out


def _has_impulse_series(aligned: pd.DataFrame) -> bool:
    if "gm_wrist_drive_impulse" not in aligned.columns:
        return False
    imp = aligned["gm_wrist_drive_impulse"].to_numpy(dtype=float)
    valid = np.isfinite(imp) & (imp > 0)
    return int(valid.sum()) >= 10


def _extract_impulse_series(
    aligned: pd.DataFrame,
    default_ref: float = 5.65,
) -> np.ndarray:
    n = len(aligned)
    if "gm_wrist_drive_impulse" not in aligned.columns:
        return np.full(n, float(default_ref), dtype=float)
    raw = aligned["gm_wrist_drive_impulse"].to_numpy(dtype=float)
    valid = np.isfinite(raw) & (raw > 0)
    if int(valid.sum()) == 0:
        return np.full(n, float(default_ref), dtype=float)
    med = float(np.median(raw[valid]))
    return pd.Series(np.where(valid, raw, np.nan)).ffill().bfill().fillna(med).to_numpy(dtype=float)


def _simulate_variant(
    aligned: pd.DataFrame,
    aeff: np.ndarray,
    *,
    name: str,
    power_cal_factor: float,
    ref_boat_speed: float,
    spm_exp: float,
    accel_exp: float,
    aeff_norm_mode: str = "adaptive_ema",  # "raw" | "clamp" | "adaptive_ema" | "impulse_absolute"
    aeff_clamp: Tuple[float, float] = (4.0, 7.0),
    aeff_session_base_alpha: float = 0.02,  # alpha par coup (WristRowerEstimator.AEFF_SESSION_BASE_ALPHA)
    handle_base_m: float = 1.05,
    handle_slope: float = 0.008,
    handle_spm_slope: float = 0.0,
    force_form_factor: float = 0.618,
    force_gain: float = 1.00,
    impulse_series: Optional[np.ndarray] = None,
    impulse_ref: float = 5.65,
    impulse_exp: float = 0.0,
    handle_impulse_slope: float = 0.0,
    algo: Optional[Dict[str, float]] = None,
) -> Dict[str, Any]:
    """
    Simule en Python une variante embarquée de WristRowerEstimator.mc + RowerDataModel.mc
    sur les entrées Garmin (spm et aEff reconstruit ou impulse absolue) et compare à la vérité terrain SmartRow.
    """
    c = algo if algo is not None else CURRENT_ALGO
    spm, active_mask = _extract_effective_spm(aligned, c)
    n = len(spm)

    ratio_min = float(c.get("AEFF_RATIO_MIN", 0.80))
    ratio_max = float(c.get("AEFF_RATIO_MAX", 1.25))
    base_min = float(c.get("AEFF_SESSION_BASE_MIN", 2.00))

    imp_safe: Optional[np.ndarray] = None
    imp_ref_safe = max(float(impulse_ref), 1.0)
    if aeff_norm_mode == "impulse_absolute":
        if impulse_series is None:
            raise ValueError("impulse_series est requis en mode aeff_norm_mode='impulse_absolute'.")
        imp_arr = np.asarray(impulse_series, dtype=float)
        imp_safe = np.where(np.isfinite(imp_arr) & (imp_arr > 0), imp_arr, imp_ref_safe)
        imp_ratio_min = float(c.get("IMPULSE_RATIO_MIN", 0.50))
        imp_ratio_max = float(c.get("IMPULSE_RATIO_MAX", 1.50))
        imp_ratio = np.clip(imp_safe / imp_ref_safe, imp_ratio_min, imp_ratio_max)
        v_boat = (
            ref_boat_speed
            * ((spm / c["CAL_REF_SPM"]) ** spm_exp)
            * (imp_ratio ** impulse_exp)
        )
        aeff_eff = aeff
    else:
        if aeff_norm_mode == "clamp":
            aeff_eff = np.clip(aeff, aeff_clamp[0], aeff_clamp[1])
            aeff_ratio = aeff_eff / c["CAL_REF_ACCEL_MS2"]
        elif aeff_norm_mode == "adaptive_ema":
            # Normalisation en ligne O(1) fidèle à WristRowerEstimator.mc (L909-922) :
            # convertit l'alpha par coup en pas 1 Hz via alpha_1hz = alpha_stroke * (spm / 60).
            base = np.empty(n, dtype=float)
            b = float(aeff[0])
            for i in range(n):
                if active_mask[i]:
                    alpha_1hz = min(0.5, max(1e-4, aeff_session_base_alpha * (float(spm[i]) / 60.0)))
                    b = (1.0 - alpha_1hz) * b + alpha_1hz * float(aeff[i])
                base[i] = max(b, base_min)
            aeff_ratio = np.clip(aeff / base, ratio_min, ratio_max)
            aeff_eff = c["CAL_REF_ACCEL_MS2"] * aeff_ratio
        else:
            aeff_eff = aeff
            aeff_ratio = aeff_eff / c["CAL_REF_ACCEL_MS2"]

        v_boat = (
            ref_boat_speed
            * ((spm / c["CAL_REF_SPM"]) ** spm_exp)
            * (aeff_ratio ** accel_exp)
        )
    watts_raw = np.clip(c["ERG_DRAG_CONST"] * (v_boat ** 3) * power_cal_factor, 0.0, c["MAX_WATTS"])
    watts = np.where(active_mask, watts_raw, 0.0)
    watts_int = np.floor(watts + 0.5)

    # Allure (/500m) identique à RowerDataModel.updateFromWristEstimation
    pace_s = np.where(
        watts_int > 0,
        np.floor(500.0 * ((c["ERG_DRAG_CONST"] / np.maximum(watts_int, 1.0)) ** (1.0 / 3.0)) + 0.5),
        np.nan,
    )

    # Distance intégrée à 1 Hz identique à RowerDataModel.onOneSecondTick
    c2_speed = np.where(watts_int > 0, (watts_int / c["ERG_DRAG_CONST"]) ** (1.0 / 3.0), 0.0)
    c2_speed = np.minimum(c2_speed, 8.33)
    dist_tared = np.cumsum(c2_speed) - c2_speed[0]

    # Longueur de tirage (cm)
    if aeff_norm_mode == "impulse_absolute" and imp_safe is not None:
        len_m = handle_base_m + (imp_safe - imp_ref_safe) * handle_impulse_slope
    else:
        len_m = (
            handle_base_m
            + (aeff_eff - c["HANDLE_LEN_REF_AEFF"]) * handle_slope
            + (spm - c["CAL_REF_SPM"]) * handle_spm_slope
        )
    len_m = np.clip(len_m, c["MIN_HANDLE_LENGTH_M"], c["MAX_HANDLE_LENGTH_M"])
    len_cm = np.floor(len_m * 100.0 + 0.5)

    # Travail par coup (J) et Force max (N)
    work_j = np.where(active_mask & (watts_int > 0), (watts_int * 60.0) / spm, np.nan)
    peak_force_n = np.where(
        np.isfinite(work_j),
        np.floor((work_j / (len_m * force_form_factor)) * force_gain + 0.5),
        np.nan,
    )

    # Évaluation face à SmartRow (vérité terrain)
    metrics: Dict[str, Any] = {}
    pairs = [
        ("power_w", "sr_power_w", watts_int, True),
        ("pace_s", "sr_pace_s", pace_s, True),
        ("distance_m", "sr_distance_m_tared", dist_tared, False),
        ("stroke_work_j", "sr_stroke_work_j", work_j, True),
        ("peak_force_n", "sr_peak_force_n", peak_force_n, True),
        ("stroke_length_cm", "sr_stroke_length_cm", len_cm, True),
    ]
    for k, sr_col, sim_v, igz in pairs:
        if sr_col not in aligned.columns:
            continue
        st = compute_pair_stats(aligned[sr_col].to_numpy(dtype=float), sim_v, ignore_zeros=igz)
        if st:
            metrics[k] = st

    final_dist_sr = float(aligned["sr_distance_m_tared"].iloc[-1])
    final_dist_sim = float(dist_tared[-1])
    loss_info = _compute_rowerrace_loss(
        aligned["sr_power_w"].to_numpy(dtype=float),
        aligned["sr_pace_s"].to_numpy(dtype=float),
        final_dist_sr,
        watts_int,
        pace_s,
        final_dist_sim,
    )

    params_out: Dict[str, float] = {
        "POWER_CALIBRATION_FACTOR": round(float(power_cal_factor), 3),
        "CAL_REF_BOAT_SPEED_MS": round(float(ref_boat_speed), 3),
        "CAL_SPM_EXP": round(float(spm_exp), 3),
        "CAL_ACCEL_EXP": round(float(accel_exp), 3),
        "AEFF_SESSION_BASE_ALPHA": round(float(aeff_session_base_alpha), 4),
        "HANDLE_LEN_BASE_M": round(float(handle_base_m), 2),
        "HANDLE_LEN_SLOPE": round(float(handle_slope), 3),
        "FORCE_FORM_FACTOR": round(float(force_form_factor), 3),
    }
    if aeff_norm_mode == "impulse_absolute":
        params_out["CAL_REF_IMPULSE_MS"] = round(float(impulse_ref), 2)
        params_out["CAL_IMPULSE_EXP"] = round(float(impulse_exp), 3)
        params_out["HANDLE_LEN_IMPULSE_SLOPE"] = round(float(handle_impulse_slope), 3)

    return {
        "name": name,
        "params": params_out,
        "loss": loss_info,
        "metrics": metrics,
        "final_dist_sr_m": final_dist_sr,
        "final_dist_sim_m": final_dist_sim,
        "final_dist_err_m": final_dist_sim - final_dist_sr,
        "final_dist_err_pct": (final_dist_sim - final_dist_sr) / final_dist_sr * 100.0 if final_dist_sr > 0 else float("nan"),
    }


def _optimize_ab_drive_tilt_candidate(
    aligned: pd.DataFrame,
    aeff: np.ndarray,
    base_params: Dict[str, float],
    algo: Dict[str, float],
    *,
    handle_base_m: float,
    handle_slope: float,
    force_form_factor: float,
) -> Optional[Dict[str, Any]]:
    """
    Modèle candidat A/B intégrant la durée/explosivité du tirage (drive_ratio = drive_s * spm / 60)
    et la compensation d'inclinaison poignet (wrist_tilt_deg) sur le même coût rowerrace.com.
    """
    has_drv = "gm_wrist_drive_ms" in aligned.columns and int((aligned["gm_wrist_drive_ms"] > 50).sum()) >= 10
    has_tilt = "gm_wrist_tilt_deg" in aligned.columns and int(np.isfinite(aligned["gm_wrist_tilt_deg"]).sum()) >= 10
    if not (has_drv or has_tilt):
        return None

    spm, active_mask = _extract_effective_spm(aligned, algo)
    sr_power = aligned["sr_power_w"].to_numpy(dtype=float)
    sr_pace = aligned["sr_pace_s"].to_numpy(dtype=float)
    sr_final_dist = float(aligned["sr_distance_m_tared"].iloc[-1])

    n = len(spm)
    drag = float(algo["ERG_DRAG_CONST"])
    ref_spm = float(algo["CAL_REF_SPM"])
    max_w = float(algo["MAX_WATTS"])
    ratio_min = float(algo.get("AEFF_RATIO_MIN", 0.80))
    ratio_max = float(algo.get("AEFF_RATIO_MAX", 1.25))
    base_min = float(algo.get("AEFF_SESSION_BASE_MIN", 2.00))

    p_cal = float(base_params["POWER_CALIBRATION_FACTOR"])
    v_ref = float(base_params["CAL_REF_BOAT_SPEED_MS"])
    spm_exp = float(base_params["CAL_SPM_EXP"])
    acc_exp = float(base_params["CAL_ACCEL_EXP"])
    base_alpha = float(base_params["AEFF_SESSION_BASE_ALPHA"])

    base = np.empty(n, dtype=float)
    b = float(aeff[0])
    for i in range(n):
        if active_mask[i]:
            alpha_1hz = min(0.5, max(1e-4, base_alpha * (float(spm[i]) / 60.0)))
            b = (1.0 - alpha_1hz) * b + alpha_1hz * float(aeff[i])
        base[i] = max(b, base_min)
    aeff_ratio = np.clip(aeff / base, ratio_min, ratio_max)
    v_base = v_ref * ((spm / ref_spm) ** spm_exp) * (aeff_ratio ** acc_exp)

    if has_drv:
        drv_raw = aligned["gm_wrist_drive_ms"].to_numpy(dtype=float) / 1000.0
        drv_valid = np.isfinite(drv_raw) & (drv_raw > 0.05)
        drv_med = float(np.median(drv_raw[drv_valid]))
        drv_s = pd.Series(np.where(drv_valid, drv_raw, np.nan)).ffill().bfill().fillna(drv_med).to_numpy(dtype=float)
        drv_ratio = np.clip((drv_s * spm) / 60.0, 0.05, 0.85)
        drv_ref = float(np.median(drv_ratio[active_mask])) if active_mask.any() else 0.25
        drv_norm = np.clip(drv_ratio / max(drv_ref, 0.05), 0.5, 2.0)
    else:
        drv_norm = np.ones(n, dtype=float)

    if has_tilt:
        tilt_raw = aligned["gm_wrist_tilt_deg"].to_numpy(dtype=float)
        tilt_valid = np.isfinite(tilt_raw)
        tilt_ref = float(np.median(tilt_raw[tilt_valid]))
        tilt_delta = (pd.Series(np.where(tilt_valid, tilt_raw, np.nan)).ffill().bfill().fillna(tilt_ref).to_numpy(dtype=float) - tilt_ref) / 45.0
    else:
        tilt_delta = np.zeros(n, dtype=float)

    bounds = [
        (0.5, 1.5),    # gain scale
        (-0.35, 0.35), # drive_ratio exponent
        (-0.25, 0.25), # tilt_deg linear sensitivity per 45 deg
    ]

    def _eval_vec(x: np.ndarray) -> Tuple[np.ndarray, np.ndarray, np.ndarray, float]:
        g_scale, drv_exp, tilt_k = [float(v) for v in x]
        tilt_fac = np.clip(1.0 + tilt_k * tilt_delta, 0.75, 1.25)
        v_boat = v_base * (drv_norm ** drv_exp) * tilt_fac
        watts = np.where(active_mask, np.clip(drag * (v_boat ** 3) * (p_cal * g_scale), 0.0, max_w), 0.0)
        watts_int = np.floor(watts + 0.5)
        pace_s = np.where(watts_int > 0, np.floor(500.0 * ((drag / np.maximum(watts_int, 1.0)) ** (1.0 / 3.0)) + 0.5), np.nan)
        speed = np.minimum(np.where(watts_int > 0, (watts_int / drag) ** (1.0 / 3.0), 0.0), 8.33)
        dist_tared = np.cumsum(speed) - speed[0]
        return watts_int, pace_s, dist_tared, float(dist_tared[-1])

    def _obj(x: np.ndarray) -> float:
        w, p, _, fd = _eval_vec(x)
        return _compute_rowerrace_loss(sr_power, sr_pace, sr_final_dist, w, p, fd)["total_loss"]

    res = minimize(_obj, np.array([1.0, 0.0, 0.0], dtype=float), method="Powell", bounds=bounds, options={"maxiter": 400})
    g_scale, drv_exp, tilt_k = [round(float(v), 3) for v in res.x]
    watts_int, pace_s, dist_tared, final_dist_sim = _eval_vec(np.array([g_scale, drv_exp, tilt_k]))

    metrics: Dict[str, Any] = {}
    for k, sr_col, sim_v, igz in [
        ("power_w", "sr_power_w", watts_int, True),
        ("pace_s", "sr_pace_s", pace_s, True),
        ("distance_m", "sr_distance_m_tared", dist_tared, False),
    ]:
        if sr_col in aligned.columns:
            st = compute_pair_stats(aligned[sr_col].to_numpy(dtype=float), sim_v, ignore_zeros=igz)
            if st:
                metrics[k] = st

    loss_info = _compute_rowerrace_loss(sr_power, sr_pace, sr_final_dist, watts_int, pace_s, final_dist_sim)
    return {
        "name": f"6. Candidat A/B (+ drive_ms={drv_exp:+.2f}, tilt={tilt_k:+.2f})",
        "params": {
            **base_params,
            "AB_GAIN_SCALE": g_scale,
            "AB_DRIVE_RATIO_EXP": drv_exp,
            "AB_TILT_PER_45DEG": tilt_k,
        },
        "loss": loss_info,
        "metrics": metrics,
        "final_dist_sr_m": sr_final_dist,
        "final_dist_sim_m": final_dist_sim,
        "final_dist_err_m": final_dist_sim - sr_final_dist,
        "final_dist_err_pct": (final_dist_sim - sr_final_dist) / sr_final_dist * 100.0 if sr_final_dist > 0 else float("nan"),
    }


HR_MIN_VALID_BPM = 40.0
HR_MAX_VALID_BPM = 230.0
HR_WARMUP_ACTIVE_SEC = 60.0
HR_MOD_MIN = 0.80
HR_MOD_MAX = 1.20
HR_DEFAULT_REST_BPM = 60.0
HR_DEFAULT_MAX_BPM = 190.0


def resolve_hr_profile(
    gm_metas: List[Optional[Dict[str, Any]]],
    aligned_frames: List[pd.DataFrame],
    *,
    hr_rest_override: Optional[float] = None,
    hr_max_override: Optional[float] = None,
) -> Dict[str, Any]:
    """
    Détermine (hr_rest_bpm, hr_max_bpm) pour la normalisation en %FC de réserve :
      - hr_rest : override CLI > user_profile.resting_heart_rate (.fit) > 60 bpm
      - hr_max  : override CLI > max(190 bpm, max FC observée dans les données)
    """
    fit_rest_vals: List[float] = []
    obs_max_vals: List[float] = []
    for meta in gm_metas:
        if not meta:
            continue
        fs = meta.get("fit_session") or {}
        rhr = fs.get("resting_heart_rate")
        if rhr is not None and np.isfinite(rhr) and HR_MIN_VALID_BPM <= float(rhr) <= 120.0:
            fit_rest_vals.append(float(rhr))
        mhr = fs.get("max_heart_rate")
        if mhr is not None and np.isfinite(mhr) and HR_MIN_VALID_BPM <= float(mhr) <= HR_MAX_VALID_BPM:
            obs_max_vals.append(float(mhr))

    for df in aligned_frames:
        if "gm_heart_rate_bpm" in df.columns:
            arr = df["gm_heart_rate_bpm"].to_numpy(dtype=float)
            valid = arr[np.isfinite(arr) & (arr >= HR_MIN_VALID_BPM) & (arr <= HR_MAX_VALID_BPM)]
            if len(valid) > 0:
                obs_max_vals.append(float(np.max(valid)))

    if hr_rest_override is not None:
        hr_rest = float(hr_rest_override)
        rest_src = "cli_override"
    elif fit_rest_vals:
        hr_rest = float(np.median(fit_rest_vals))
        rest_src = "fit_user_profile"
    else:
        hr_rest = HR_DEFAULT_REST_BPM
        rest_src = "default"

    obs_max = max(obs_max_vals) if obs_max_vals else 0.0
    if hr_max_override is not None:
        hr_max = float(hr_max_override)
        max_src = "cli_override"
    elif obs_max > HR_DEFAULT_MAX_BPM:
        hr_max = float(obs_max)
        max_src = "observed_max"
    else:
        hr_max = HR_DEFAULT_MAX_BPM
        max_src = "default"

    if hr_max < hr_rest + 40.0:
        hr_max = hr_rest + 40.0

    return {
        "hr_rest_bpm": round(hr_rest, 1),
        "hr_max_bpm": round(hr_max, 1),
        "hr_rest_source": rest_src,
        "hr_max_source": max_src,
    }


def _extract_valid_hr_series(aligned: pd.DataFrame) -> Tuple[np.ndarray, np.ndarray]:
    """Retourne (hr_arr, valid_mask) pour gm_heart_rate_bpm sur [40..230] bpm."""
    n = len(aligned)
    if "gm_heart_rate_bpm" not in aligned.columns:
        return np.full(n, np.nan, dtype=float), np.zeros(n, dtype=bool)
    hr = aligned["gm_heart_rate_bpm"].to_numpy(dtype=float)
    valid = np.isfinite(hr) & (hr >= HR_MIN_VALID_BPM) & (hr <= HR_MAX_VALID_BPM)
    return hr, valid


def compute_heart_rate_diagnostics(
    aligned: pd.DataFrame,
    active_mask: np.ndarray,
    hr_profile: Dict[str, Any],
) -> Dict[str, Any]:
    """
    Diagnostic cardio complet pour une séance :
      - couverture %, stats bpm et %FC réserve
      - corrélation r(FC, Puissance SmartRow) à lag=0 et lag physiologique optimal (0..60 s)
      - dérive cardiaque (1er tiers post-échauffement vs dernier tiers)
      - comparaison FC Garmin vs FC SmartRow si présente des deux côtés
    """
    hr, valid = _extract_valid_hr_series(aligned)
    act = active_mask & valid
    n_act_total = int(active_mask.sum())
    n_act_valid = int(act.sum())
    if n_act_valid < 10:
        return {
            "present": False,
            "n_active_valid": n_act_valid,
            "coverage_pct": (100.0 * n_act_valid / n_act_total) if n_act_total > 0 else 0.0,
            "hr_profile": dict(hr_profile),
        }

    hr_rest = float(hr_profile["hr_rest_bpm"])
    hr_max = float(hr_profile["hr_max_bpm"])
    hr_span = max(hr_max - hr_rest, 40.0)
    hr_act = hr[act]
    hrr_act = np.clip((hr_act - hr_rest) / hr_span, 0.0, 1.10) * 100.0

    r_lag0 = float("nan")
    best_lag_s = 0
    r_best_lag = float("nan")
    if "sr_power_w" in aligned.columns:
        sr_p = aligned["sr_power_w"].to_numpy(dtype=float)
        m0 = act & np.isfinite(sr_p) & (sr_p > 0)
        if int(m0.sum()) >= 10 and np.std(hr[m0]) > 1e-9 and np.std(sr_p[m0]) > 1e-9:
            r_lag0 = float(pearsonr(hr[m0], sr_p[m0])[0])
            r_best_lag = r_lag0
        # Lag physiologique : HR(t + lag) corrélée à Power_SR(t) pour lag in 0..60 s
        n = len(hr)
        for lag in range(0, min(61, max(1, n // 4))):
            if lag == 0:
                h_s, p_s, m_s = hr, sr_p, act
            else:
                h_s = hr[lag:]
                p_s = sr_p[:-lag]
                m_s = valid[lag:] & active_mask[:-lag]
            m_l = m_s & np.isfinite(p_s) & (p_s > 0)
            if int(m_l.sum()) < 15:
                continue
            if np.std(h_s[m_l]) > 1e-9 and np.std(p_s[m_l]) > 1e-9:
                r_l = float(pearsonr(h_s[m_l], p_s[m_l])[0])
                if not np.isfinite(r_best_lag) or r_l > r_best_lag:
                    r_best_lag = r_l
                    best_lag_s = lag

    # Dérive cardiaque : 1er tiers post-échauffement (après 60 s actives) vs dernier tiers
    cum_act = np.cumsum(active_mask.astype(float))
    post_warm = act & (cum_act >= HR_WARMUP_ACTIVE_SEC)
    idx_pw = np.flatnonzero(post_warm)
    drift_bpm = float("nan")
    eff_drift_pct = float("nan")
    if len(idx_pw) >= 30:
        k = len(idx_pw) // 3
        first_idx = idx_pw[:k]
        last_idx = idx_pw[-k:]
        hr_first = float(np.mean(hr[first_idx]))
        hr_last = float(np.mean(hr[last_idx]))
        drift_bpm = hr_last - hr_first
        if "sr_power_w" in aligned.columns:
            sr_p = aligned["sr_power_w"].to_numpy(dtype=float)
            p1 = sr_p[first_idx]
            p2 = sr_p[last_idx]
            p1_v = p1[np.isfinite(p1) & (p1 > 0)]
            p2_v = p2[np.isfinite(p2) & (p2 > 0)]
            if len(p1_v) >= 5 and len(p2_v) >= 5 and hr_first > 0 and hr_last > 0:
                eff1 = float(np.mean(p1_v)) / hr_first
                eff2 = float(np.mean(p2_v)) / hr_last
                if eff1 > 1e-6:
                    eff_drift_pct = (eff2 - eff1) / eff1 * 100.0

    sr_vs_gm_hr: Optional[Dict[str, float]] = None
    if "sr_heart_rate_bpm" in aligned.columns:
        sr_hr = aligned["sr_heart_rate_bpm"].to_numpy(dtype=float)
        st = compute_pair_stats(sr_hr, hr, ignore_zeros=True)
        if st:
            sr_vs_gm_hr = st

    return {
        "present": True,
        "n_active_valid": n_act_valid,
        "coverage_pct": (100.0 * n_act_valid / n_act_total) if n_act_total > 0 else 0.0,
        "min_bpm": float(np.min(hr_act)),
        "p10_bpm": float(np.percentile(hr_act, 10)),
        "p50_bpm": float(np.percentile(hr_act, 50)),
        "mean_bpm": float(np.mean(hr_act)),
        "p90_bpm": float(np.percentile(hr_act, 90)),
        "max_bpm": float(np.max(hr_act)),
        "mean_hrr_pct": float(np.mean(hrr_act)),
        "p50_hrr_pct": float(np.percentile(hrr_act, 50)),
        "r_hr_vs_sr_power": r_lag0,
        "best_hr_lag_s": int(best_lag_s),
        "r_hr_vs_sr_power_best_lag": r_best_lag,
        "cardiac_drift_bpm": drift_bpm,
        "efficiency_w_per_bpm_drift_pct": eff_drift_pct,
        "sr_vs_gm_hr": sr_vs_gm_hr,
        "hr_profile": dict(hr_profile),
    }


def _compute_hr_modulation_factor(
    aligned: pd.DataFrame,
    active_mask: np.ndarray,
    hr_profile: Dict[str, Any],
    *,
    hr_ref_hrr: float,
    hr_k: float,
    drift_k: float,
) -> np.ndarray:
    """
    Calcule le facteur multiplicatif borné [0.80..1.20] sur v_boat à partir du %FC réserve :
      - Rampe douce sur les 60 premières secondes actives (échauffement).
      - Compensation linéaire lente de la dérive cardiaque (drift_k par 30 min actives).
      - Fallback transparent (= 1.0) dès que la FC est absente ou invalide (<40 ou >230 bpm).
    """
    n = len(aligned)
    hr, valid = _extract_valid_hr_series(aligned)
    if int((active_mask & valid).sum()) < 10:
        return np.ones(n, dtype=float)

    hr_rest = float(hr_profile["hr_rest_bpm"])
    hr_max = float(hr_profile["hr_max_bpm"])
    hr_span = max(hr_max - hr_rest, 40.0)

    cum_active_s = np.cumsum(active_mask.astype(float))
    warmup_w = np.clip(cum_active_s / HR_WARMUP_ACTIVE_SEC, 0.0, 1.0)
    hrr = np.where(valid, np.clip((hr - hr_rest) / hr_span, 0.05, 1.05), hr_ref_hrr)
    hrr_eff = hrr - drift_k * (cum_active_s / 1800.0)
    raw_fac = 1.0 + warmup_w * hr_k * (hrr_eff - hr_ref_hrr)
    return np.where(valid, np.clip(raw_fac, HR_MOD_MIN, HR_MOD_MAX), 1.0)


def _optimize_ab_hr_candidate(
    aligned: pd.DataFrame,
    aeff: np.ndarray,
    base_params: Dict[str, float],
    algo: Dict[str, float],
    hr_profile: Dict[str, Any],
) -> Optional[Dict[str, Any]]:
    """
    Modèle candidat A/B Cardio (par séance) basé sur %FC de réserve avec garde-fous physiologiques :
      - rampe d'échauffement 60 s
      - compensation de dérive cardiaque lente
      - modulation bornée ±20 % sur v_boat et fallback transparent (= 1.0) si FC absente/invalide.
    """
    spm, active_mask = _extract_effective_spm(aligned, algo)
    hr, valid_hr = _extract_valid_hr_series(aligned)
    act_hr = active_mask & valid_hr
    if int(act_hr.sum()) < 10:
        return None

    sr_power = aligned["sr_power_w"].to_numpy(dtype=float)
    sr_pace = aligned["sr_pace_s"].to_numpy(dtype=float)
    sr_final_dist = float(aligned["sr_distance_m_tared"].iloc[-1])

    hr_rest = float(hr_profile["hr_rest_bpm"])
    hr_max = float(hr_profile["hr_max_bpm"])
    hr_span = max(hr_max - hr_rest, 40.0)
    hr_ref_hrr = float(np.median(np.clip((hr[act_hr] - hr_rest) / hr_span, 0.05, 1.05)))

    n = len(spm)
    drag = float(algo["ERG_DRAG_CONST"])
    ref_spm = float(algo["CAL_REF_SPM"])
    max_w = float(algo["MAX_WATTS"])
    ratio_min = float(algo.get("AEFF_RATIO_MIN", 0.80))
    ratio_max = float(algo.get("AEFF_RATIO_MAX", 1.25))
    base_min = float(algo.get("AEFF_SESSION_BASE_MIN", 2.00))

    p_cal = float(base_params["POWER_CALIBRATION_FACTOR"])
    v_ref = float(base_params["CAL_REF_BOAT_SPEED_MS"])
    spm_exp = float(base_params["CAL_SPM_EXP"])
    acc_exp = float(base_params["CAL_ACCEL_EXP"])
    base_alpha = float(base_params["AEFF_SESSION_BASE_ALPHA"])

    base = np.empty(n, dtype=float)
    b = float(aeff[0])
    for i in range(n):
        if active_mask[i]:
            alpha_1hz = min(0.5, max(1e-4, base_alpha * (float(spm[i]) / 60.0)))
            b = (1.0 - alpha_1hz) * b + alpha_1hz * float(aeff[i])
        base[i] = max(b, base_min)
    aeff_ratio = np.clip(aeff / base, ratio_min, ratio_max)
    v_base = v_ref * ((spm / ref_spm) ** spm_exp) * (aeff_ratio ** acc_exp)

    bounds = [
        (0.60, 1.40),   # gain scale
        (-0.60, 0.60),  # hr_k (sensibilité v_boat par unité de %HRR)
        (-0.25, 0.25),  # drift_k (dérive %HRR compensée par 30 min actives)
    ]

    def _eval_vec(x: np.ndarray) -> Tuple[np.ndarray, np.ndarray, np.ndarray, float]:
        g_scale, hr_k, drift_k = [float(v) for v in x]
        hr_fac = _compute_hr_modulation_factor(
            aligned,
            active_mask,
            hr_profile,
            hr_ref_hrr=hr_ref_hrr,
            hr_k=hr_k,
            drift_k=drift_k,
        )
        v_boat = v_base * hr_fac
        watts = np.where(active_mask, np.clip(drag * (v_boat ** 3) * (p_cal * g_scale), 0.0, max_w), 0.0)
        watts_int = np.floor(watts + 0.5)
        pace_s = np.where(watts_int > 0, np.floor(500.0 * ((drag / np.maximum(watts_int, 1.0)) ** (1.0 / 3.0)) + 0.5), np.nan)
        speed = np.minimum(np.where(watts_int > 0, (watts_int / drag) ** (1.0 / 3.0), 0.0), 8.33)
        dist_tared = np.cumsum(speed) - speed[0]
        return watts_int, pace_s, dist_tared, float(dist_tared[-1])

    def _obj(x: np.ndarray) -> float:
        w, p, _, fd = _eval_vec(x)
        return _compute_rowerrace_loss(sr_power, sr_pace, sr_final_dist, w, p, fd)["total_loss"]

    best_res = None
    for x0 in ([1.0, 0.0, 0.0], [1.0, 0.15, 0.03]):
        cand = minimize(_obj, np.array(x0, dtype=float), method="Powell", bounds=bounds, options={"maxiter": 400})
        if best_res is None or cand.fun < best_res.fun:
            best_res = cand

    g_scale, hr_k, drift_k = [round(float(v), 3) for v in best_res.x]
    watts_int, pace_s, dist_tared, final_dist_sim = _eval_vec(np.array([g_scale, hr_k, drift_k]))

    metrics: Dict[str, Any] = {}
    for k, sr_col, sim_v, igz in [
        ("power_w", "sr_power_w", watts_int, True),
        ("pace_s", "sr_pace_s", pace_s, True),
        ("distance_m", "sr_distance_m_tared", dist_tared, False),
    ]:
        if sr_col in aligned.columns:
            st = compute_pair_stats(aligned[sr_col].to_numpy(dtype=float), sim_v, ignore_zeros=igz)
            if st:
                metrics[k] = st

    loss_info = _compute_rowerrace_loss(sr_power, sr_pace, sr_final_dist, watts_int, pace_s, final_dist_sim)
    return {
        "name": f"7. Candidat A/B Cardio (HRR_k={hr_k:+.2f}, drift={drift_k:+.2f})",
        "params": {
            **base_params,
            "AB_HR_GAIN_SCALE": g_scale,
            "AB_HR_HRR_K": hr_k,
            "AB_HR_DRIFT_PER_30MIN": drift_k,
            "AB_HR_REF_HRR": round(hr_ref_hrr, 3),
            "AB_HR_REST_BPM": hr_rest,
            "AB_HR_MAX_BPM": hr_max,
        },
        "loss": loss_info,
        "metrics": metrics,
        "final_dist_sr_m": sr_final_dist,
        "final_dist_sim_m": final_dist_sim,
        "final_dist_err_m": final_dist_sim - sr_final_dist,
        "final_dist_err_pct": (final_dist_sim - sr_final_dist) / sr_final_dist * 100.0 if sr_final_dist > 0 else float("nan"),
    }


def _optimize_ab_hr_candidate_multi(
    precomp: List[Dict[str, Any]],
    base_params: Dict[str, float],
    algo: Dict[str, float],
    hr_profile: Dict[str, Any],
) -> Optional[Dict[str, Any]]:
    """
    Modèle candidat A/B Cardio global sur l'ensemble des séances appariées :
      - Utilise une référence %FC réserve globale (capture aussi les différences d'intensité entre séances)
      - Fallback transparent (facteur = 1.0) sur les séances ou instants sans FC valide.
    """
    hr_rest = float(hr_profile["hr_rest_bpm"])
    hr_max = float(hr_profile["hr_max_bpm"])
    hr_span = max(hr_max - hr_rest, 40.0)

    all_hrr: List[np.ndarray] = []
    sessions_with_hr = 0
    for item in precomp:
        hr, valid = _extract_valid_hr_series(item["aligned"])
        act_hr = item["active_mask"] & valid
        if int(act_hr.sum()) >= 10:
            sessions_with_hr += 1
            all_hrr.append(np.clip((hr[act_hr] - hr_rest) / hr_span, 0.05, 1.05))

    if sessions_with_hr == 0:
        return None

    hr_ref_hrr = float(np.median(np.concatenate(all_hrr)))

    drag = float(algo["ERG_DRAG_CONST"])
    ref_spm = float(algo["CAL_REF_SPM"])
    max_w = float(algo["MAX_WATTS"])
    ratio_min = float(algo.get("AEFF_RATIO_MIN", 0.80))
    ratio_max = float(algo.get("AEFF_RATIO_MAX", 1.25))
    base_min = float(algo.get("AEFF_SESSION_BASE_MIN", 2.00))

    p_cal = float(base_params["POWER_CALIBRATION_FACTOR"])
    v_ref = float(base_params["CAL_REF_BOAT_SPEED_MS"])
    spm_exp = float(base_params["CAL_SPM_EXP"])
    acc_exp = float(base_params["CAL_ACCEL_EXP"])
    base_alpha = float(base_params["AEFF_SESSION_BASE_ALPHA"])
    opt_w_mean = base_params.get("DRIVE_MEAN_ACCEL_WEIGHT")

    session_bases: List[np.ndarray] = []
    weights = [item["weight"] for item in precomp]
    total_weight = float(sum(weights))
    for item in precomp:
        aeff_cur = (
            _compute_aeff_from_components(item["aligned"], float(opt_w_mean), algo)
            if (opt_w_mean is not None and item["has_drive_components"])
            else item["aeff"]
        )
        spm = item["spm"]
        active_mask = item["active_mask"]
        n = item["n"]
        base = np.empty(n, dtype=float)
        b = float(aeff_cur[0])
        for i in range(n):
            if active_mask[i]:
                alpha_1hz = min(0.5, max(1e-4, base_alpha * (float(spm[i]) / 60.0)))
                b = (1.0 - alpha_1hz) * b + alpha_1hz * float(aeff_cur[i])
            base[i] = max(b, base_min)
        aeff_ratio = np.clip(aeff_cur / base, ratio_min, ratio_max)
        session_bases.append(v_ref * ((spm / ref_spm) ** spm_exp) * (aeff_ratio ** acc_exp))

    bounds = [
        (0.60, 1.40),
        (-0.60, 0.60),
        (-0.25, 0.25),
    ]

    def _eval_session(idx: int, x: np.ndarray) -> Tuple[np.ndarray, np.ndarray, np.ndarray, float]:
        g_scale, hr_k, drift_k = [float(v) for v in x]
        item = precomp[idx]
        active_mask = item["active_mask"]
        hr_fac = _compute_hr_modulation_factor(
            item["aligned"],
            active_mask,
            hr_profile,
            hr_ref_hrr=hr_ref_hrr,
            hr_k=hr_k,
            drift_k=drift_k,
        )
        v_boat = session_bases[idx] * hr_fac
        watts = np.where(active_mask, np.clip(drag * (v_boat ** 3) * (p_cal * g_scale), 0.0, max_w), 0.0)
        watts_int = np.floor(watts + 0.5)
        pace_s = np.where(watts_int > 0, np.floor(500.0 * ((drag / np.maximum(watts_int, 1.0)) ** (1.0 / 3.0)) + 0.5), np.nan)
        speed = np.minimum(np.where(watts_int > 0, (watts_int / drag) ** (1.0 / 3.0), 0.0), 8.33)
        dist_tared = np.cumsum(speed) - speed[0]
        return watts_int, pace_s, dist_tared, float(dist_tared[-1])

    def _obj(x: np.ndarray) -> float:
        loss_sum = 0.0
        for idx, item in enumerate(precomp):
            w, p, _, fd = _eval_session(idx, x)
            loss_s = _compute_rowerrace_loss(item["sr_power"], item["sr_pace"], item["sr_final_dist"], w, p, fd)["total_loss"]
            loss_sum += item["weight"] * loss_s
        return loss_sum / max(total_weight, 1.0)

    best_res = None
    for x0 in ([1.0, 0.0, 0.0], [1.0, 0.15, 0.03]):
        cand = minimize(_obj, np.array(x0, dtype=float), method="Powell", bounds=bounds, options={"maxiter": 400})
        if best_res is None or cand.fun < best_res.fun:
            best_res = cand

    g_scale, hr_k, drift_k = [round(float(v), 3) for v in best_res.x]
    x_opt = np.array([g_scale, hr_k, drift_k], dtype=float)

    per_session_variants: List[Dict[str, Any]] = []
    for idx, item in enumerate(precomp):
        watts_int, pace_s, dist_tared, final_dist_sim = _eval_session(idx, x_opt)
        metrics: Dict[str, Any] = {}
        aligned = item["aligned"]
        for k, sr_col, sim_v, igz in [
            ("power_w", "sr_power_w", watts_int, True),
            ("pace_s", "sr_pace_s", pace_s, True),
            ("distance_m", "sr_distance_m_tared", dist_tared, False),
        ]:
            if sr_col in aligned.columns:
                st = compute_pair_stats(aligned[sr_col].to_numpy(dtype=float), sim_v, ignore_zeros=igz)
                if st:
                    metrics[k] = st
        loss_info = _compute_rowerrace_loss(item["sr_power"], item["sr_pace"], item["sr_final_dist"], watts_int, pace_s, final_dist_sim)
        per_session_variants.append(
            {
                "name": f"7. Candidat A/B Cardio global (HRR_k={hr_k:+.2f}, drift={drift_k:+.2f})",
                "loss": loss_info,
                "metrics": metrics,
                "final_dist_sr_m": item["sr_final_dist"],
                "final_dist_sim_m": final_dist_sim,
                "final_dist_err_m": final_dist_sim - item["sr_final_dist"],
                "final_dist_err_pct": (
                    (final_dist_sim - item["sr_final_dist"]) / item["sr_final_dist"] * 100.0
                    if item["sr_final_dist"] > 0
                    else float("nan")
                ),
            }
        )

    params_out = {
        **base_params,
        "AB_HR_GAIN_SCALE": g_scale,
        "AB_HR_HRR_K": hr_k,
        "AB_HR_DRIFT_PER_30MIN": drift_k,
        "AB_HR_REF_HRR": round(hr_ref_hrr, 3),
        "AB_HR_REST_BPM": hr_rest,
        "AB_HR_MAX_BPM": hr_max,
        "AB_HR_SESSIONS_WITH_HR": sessions_with_hr,
        "AB_HR_TOTAL_SESSIONS": len(precomp),
    }
    return _aggregate_variant_results(
        f"7. Candidat A/B Cardio global (HRR_k={hr_k:+.2f}, drift={drift_k:+.2f})",
        per_session_variants,
        weights,
        params=params_out,
    )


def _fit_handle_impulse_params(
    imp_list: List[np.ndarray],
    sr_len_list: List[Optional[np.ndarray]],
    active_list: List[np.ndarray],
    impulse_ref: float,
    default_base_m: float,
    algo: Dict[str, float],
) -> Tuple[float, float]:
    """Ajuste (HANDLE_LEN_BASE_M, HANDLE_LEN_IMPULSE_SLOPE) sur la longueur SmartRow."""
    min_len = float(algo["MIN_HANDLE_LENGTH_M"])
    max_len = float(algo["MAX_HANDLE_LENGTH_M"])
    xs: List[np.ndarray] = []
    ys: List[np.ndarray] = []
    for imp, sr_len_cm, act in zip(imp_list, sr_len_list, active_list):
        if sr_len_cm is None:
            continue
        m = act & np.isfinite(imp) & (imp > 0) & np.isfinite(sr_len_cm) & (sr_len_cm > 0)
        if int(m.sum()) >= 5:
            xs.append(imp[m])
            ys.append(sr_len_cm[m] / 100.0)
    if not xs:
        return round(float(np.clip(default_base_m, min_len, max_len)), 2), 0.0

    imp_all = np.concatenate(xs)
    len_all = np.concatenate(ys)

    def _len_obj(p: np.ndarray) -> float:
        base_m, slope = float(p[0]), float(p[1])
        pred = np.clip(base_m + (imp_all - impulse_ref) * slope, min_len, max_len)
        return float(np.mean((pred - len_all) ** 2))

    x0 = np.array([float(np.clip(np.mean(len_all), min_len, max_len)), 0.05], dtype=float)
    bounds = [(min_len, max_len), (0.00, 0.50)]
    res = minimize(_len_obj, x0, method="L-BFGS-B", bounds=bounds, options={"maxiter": 200})
    return round(float(res.x[0]), 2), round(float(res.x[1]), 3)


def _optimize_ab_impulse_absolute_candidate(
    aligned: pd.DataFrame,
    aeff: np.ndarray,
    algo: Dict[str, float],
    *,
    handle_base_m: float,
    force_form_factor: float,
) -> Optional[Dict[str, Any]]:
    """
    Modèle candidat A/B 'impulse_absolute' (mono-séance) utilisant directement
    gm_wrist_drive_impulse sans EMA auto-normalisante.
    Optimise (power_cal_factor, spm_exp, impulse_exp, handle_base_m, handle_impulse_slope).
    """
    if not _has_impulse_series(aligned):
        return None

    spm, active_mask = _extract_effective_spm(aligned, algo)
    imp_raw = aligned["gm_wrist_drive_impulse"].to_numpy(dtype=float)
    valid_imp = active_mask & np.isfinite(imp_raw) & (imp_raw > 0)
    if int(valid_imp.sum()) < 10:
        return None
    impulse_ref = round(float(np.median(imp_raw[valid_imp])), 2)
    imp_series = _extract_impulse_series(aligned, default_ref=impulse_ref)

    sr_power = aligned["sr_power_w"].to_numpy(dtype=float)
    sr_pace = aligned["sr_pace_s"].to_numpy(dtype=float)
    sr_final_dist = float(aligned["sr_distance_m_tared"].iloc[-1])

    drag = float(algo["ERG_DRAG_CONST"])
    v_ref = float(algo["CAL_REF_BOAT_SPEED_MS"])
    ref_spm = float(algo["CAL_REF_SPM"])
    max_w = float(algo["MAX_WATTS"])
    imp_ratio = np.clip(imp_series / max(impulse_ref, 1.0), 0.60, 1.50)

    bounds = [
        (0.25, 1.50),  # power_cal_factor
        (0.15, 0.90),  # spm_exp
        (0.00, 1.20),  # impulse_exp
    ]

    def _obj(x: np.ndarray) -> float:
        p_cal, spm_exp, imp_exp = [float(v) for v in x]
        v_boat = v_ref * ((spm / ref_spm) ** spm_exp) * (imp_ratio ** imp_exp)
        watts = np.where(active_mask, np.clip(drag * (v_boat ** 3) * p_cal, 0.0, max_w), 0.0)
        pace = np.where(watts > 0, 500.0 * ((drag / np.maximum(watts, 1.0)) ** (1.0 / 3.0)), np.nan)
        speed = np.minimum(np.where(watts > 0, (watts / drag) ** (1.0 / 3.0), 0.0), 8.33)
        final_dist = float(np.sum(speed) - speed[0])
        return _compute_rowerrace_loss(sr_power, sr_pace, sr_final_dist, watts, pace, final_dist)["total_loss"]

    p_cal_init = float(np.clip(algo["POWER_CALIBRATION_FACTOR"], 0.25, 1.50))
    best_res = None
    for x0 in (
        [p_cal_init, float(np.clip(algo["CAL_SPM_EXP"], 0.15, 0.90)), 0.20],
        [p_cal_init, 0.50, 0.40],
    ):
        rp = minimize(_obj, np.array(x0, dtype=float), method="Powell", bounds=bounds, options={"maxiter": 500, "ftol": 1e-5})
        rl = minimize(_obj, rp.x, method="L-BFGS-B", bounds=bounds, options={"maxiter": 200})
        cand = rl if rl.fun <= rp.fun else rp
        if best_res is None or cand.fun < best_res.fun:
            best_res = cand

    opt_p_cal = round(float(best_res.x[0]), 3)
    opt_spm_exp = round(float(best_res.x[1]), 3)
    opt_imp_exp = round(float(best_res.x[2]), 3)
    sr_len_arr = aligned["sr_stroke_length_cm"].to_numpy(dtype=float) if "sr_stroke_length_cm" in aligned.columns else None
    opt_handle_base_m, opt_handle_imp_slope = _fit_handle_impulse_params(
        [imp_series], [sr_len_arr], [active_mask], impulse_ref, handle_base_m, algo
    )

    name = f"8. Candidat A/B Impulse absolu (exp={opt_imp_exp:.2f}, ref={impulse_ref:.2f})"
    return _simulate_variant(
        aligned,
        aeff,
        name=name,
        power_cal_factor=opt_p_cal,
        ref_boat_speed=v_ref,
        spm_exp=opt_spm_exp,
        accel_exp=0.0,
        aeff_norm_mode="impulse_absolute",
        handle_base_m=opt_handle_base_m,
        handle_slope=0.0,
        force_form_factor=force_form_factor,
        impulse_series=imp_series,
        impulse_ref=impulse_ref,
        impulse_exp=opt_imp_exp,
        handle_impulse_slope=opt_handle_imp_slope,
        algo=algo,
    )


def _optimize_ab_impulse_absolute_candidate_multi(
    precomp: List[Dict[str, Any]],
    algo: Dict[str, float],
    *,
    handle_base_m: float,
    force_form_factor: float,
) -> Optional[Dict[str, Any]]:
    """
    Modèle candidat A/B 'impulse_absolute' global sur l'ensemble des séances.
    Les séances sans gm_wrist_drive_impulse utilisent imp_ratio = 1.0 (repli neutre).
    """
    all_valid_imp: List[np.ndarray] = []
    sessions_with_imp = 0
    for item in precomp:
        aligned = item["aligned"]
        if _has_impulse_series(aligned):
            raw = aligned["gm_wrist_drive_impulse"].to_numpy(dtype=float)
            valid = item["active_mask"] & np.isfinite(raw) & (raw > 0)
            if int(valid.sum()) >= 10:
                sessions_with_imp += 1
                all_valid_imp.append(raw[valid])

    if sessions_with_imp == 0:
        return None

    impulse_ref = round(float(np.median(np.concatenate(all_valid_imp))), 2)
    imp_series_list: List[np.ndarray] = []
    imp_ratio_list: List[np.ndarray] = []
    sr_len_list: List[Optional[np.ndarray]] = []
    for item in precomp:
        aligned = item["aligned"]
        if _has_impulse_series(aligned):
            imp_s = _extract_impulse_series(aligned, default_ref=impulse_ref)
        else:
            imp_s = np.full(item["n"], impulse_ref, dtype=float)
        imp_series_list.append(imp_s)
        imp_ratio_list.append(np.clip(imp_s / max(impulse_ref, 1.0), 0.60, 1.50))
        sr_len_list.append(
            aligned["sr_stroke_length_cm"].to_numpy(dtype=float)
            if (_has_impulse_series(aligned) and "sr_stroke_length_cm" in aligned.columns)
            else None
        )

    drag = float(algo["ERG_DRAG_CONST"])
    v_ref = float(algo["CAL_REF_BOAT_SPEED_MS"])
    ref_spm = float(algo["CAL_REF_SPM"])
    max_w = float(algo["MAX_WATTS"])
    weights = [item["weight"] for item in precomp]
    total_weight = float(sum(weights))

    bounds = [
        (0.25, 1.50),  # power_cal_factor
        (0.15, 0.90),  # spm_exp
        (0.00, 1.20),  # impulse_exp
    ]

    def _obj(x: np.ndarray) -> float:
        p_cal, spm_exp, imp_exp = [float(v) for v in x]
        loss_sum = 0.0
        for item, imp_ratio in zip(precomp, imp_ratio_list):
            spm = item["spm"]
            active_mask = item["active_mask"]
            v_boat = v_ref * ((spm / ref_spm) ** spm_exp) * (imp_ratio ** imp_exp)
            watts = np.where(active_mask, np.clip(drag * (v_boat ** 3) * p_cal, 0.0, max_w), 0.0)
            pace = np.where(watts > 0, 500.0 * ((drag / np.maximum(watts, 1.0)) ** (1.0 / 3.0)), np.nan)
            speed = np.minimum(np.where(watts > 0, (watts / drag) ** (1.0 / 3.0), 0.0), 8.33)
            final_dist = float(np.sum(speed) - speed[0])
            loss_s = _compute_rowerrace_loss(
                item["sr_power"], item["sr_pace"], item["sr_final_dist"], watts, pace, final_dist
            )["total_loss"]
            loss_sum += item["weight"] * loss_s
        return loss_sum / max(total_weight, 1.0)

    p_cal_init = float(np.clip(algo["POWER_CALIBRATION_FACTOR"], 0.25, 1.50))
    best_res = None
    for x0 in (
        [p_cal_init, float(np.clip(algo["CAL_SPM_EXP"], 0.15, 0.90)), 0.20],
        [p_cal_init, 0.50, 0.40],
    ):
        rp = minimize(_obj, np.array(x0, dtype=float), method="Powell", bounds=bounds, options={"maxiter": 500, "ftol": 1e-5})
        rl = minimize(_obj, rp.x, method="L-BFGS-B", bounds=bounds, options={"maxiter": 200})
        cand = rl if rl.fun <= rp.fun else rp
        if best_res is None or cand.fun < best_res.fun:
            best_res = cand

    opt_p_cal = round(float(best_res.x[0]), 3)
    opt_spm_exp = round(float(best_res.x[1]), 3)
    opt_imp_exp = round(float(best_res.x[2]), 3)
    opt_handle_base_m, opt_handle_imp_slope = _fit_handle_impulse_params(
        imp_series_list,
        sr_len_list,
        [item["active_mask"] for item in precomp],
        impulse_ref,
        handle_base_m,
        algo,
    )

    name = f"8. Candidat A/B Impulse absolu (exp={opt_imp_exp:.2f}, ref={impulse_ref:.2f})"
    per_session_variants: List[Dict[str, Any]] = []
    for item, imp_s in zip(precomp, imp_series_list):
        per_session_variants.append(
            _simulate_variant(
                item["aligned"],
                item["aeff"],
                name=name,
                power_cal_factor=opt_p_cal,
                ref_boat_speed=v_ref,
                spm_exp=opt_spm_exp,
                accel_exp=0.0,
                aeff_norm_mode="impulse_absolute",
                handle_base_m=opt_handle_base_m,
                handle_slope=0.0,
                force_form_factor=force_form_factor,
                impulse_series=imp_s,
                impulse_ref=impulse_ref,
                impulse_exp=opt_imp_exp,
                handle_impulse_slope=opt_handle_imp_slope,
                algo=algo,
            )
        )

    params_out = {
        "POWER_CALIBRATION_FACTOR": opt_p_cal,
        "CAL_REF_BOAT_SPEED_MS": round(v_ref, 3),
        "CAL_SPM_EXP": opt_spm_exp,
        "CAL_REF_IMPULSE_MS": impulse_ref,
        "CAL_IMPULSE_EXP": opt_imp_exp,
        "HANDLE_LEN_BASE_M": opt_handle_base_m,
        "HANDLE_LEN_IMPULSE_SLOPE": opt_handle_imp_slope,
        "AB_IMPULSE_SESSIONS_WITH_IMPULSE": sessions_with_imp,
        "AB_IMPULSE_TOTAL_SESSIONS": len(precomp),
    }
    return _aggregate_variant_results(name, per_session_variants, weights, params=params_out)


def optimize_ftms_calibration(
    aligned: pd.DataFrame,
    aeff: np.ndarray,
    algo: Dict[str, float],
    *,
    handle_base_m: float,
    handle_slope: float,
    force_form_factor: float,
    hr_profile: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """
    Optimisation libre des paramètres FTMS de WristRowerEstimator.mc :
      - POWER_CALIBRATION_FACTOR
      - CAL_REF_BOAT_SPEED_MS
      - CAL_SPM_EXP
      - CAL_ACCEL_EXP
      - AEFF_SESSION_BASE_ALPHA
      - + DRIVE_MEAN_ACCEL_WEIGHT (si wrist_drive_impulse / peak / drive_ms sont présents)
    pour minimiser la fonction de coût pondérée rowerrace.com face à la référence SmartRow.
    """
    spm, active_mask = _extract_effective_spm(aligned, algo)
    sr_power = aligned["sr_power_w"].to_numpy(dtype=float)
    sr_pace = aligned["sr_pace_s"].to_numpy(dtype=float)
    sr_final_dist = float(aligned["sr_distance_m_tared"].iloc[-1])

    ratio_min = float(algo.get("AEFF_RATIO_MIN", 0.80))
    ratio_max = float(algo.get("AEFF_RATIO_MAX", 1.25))
    base_min = float(algo.get("AEFF_SESSION_BASE_MIN", 2.00))
    drag = float(algo["ERG_DRAG_CONST"])
    ref_spm = float(algo["CAL_REF_SPM"])
    max_w = float(algo["MAX_WATTS"])
    n = len(spm)
    optimize_w_mean = _has_drive_components(aligned)

    bounds = [
        (0.25, 1.50),    # POWER_CALIBRATION_FACTOR
        (3.00, 4.80),    # CAL_REF_BOAT_SPEED_MS
        (0.15, 0.90),    # CAL_SPM_EXP
        (0.00, 0.35),    # CAL_ACCEL_EXP
        (0.002, 0.150),  # AEFF_SESSION_BASE_ALPHA
    ]
    if optimize_w_mean:
        bounds.append((0.00, 1.00))  # DRIVE_MEAN_ACCEL_WEIGHT

    def _objective(x: np.ndarray) -> float:
        p_cal, v_ref, spm_exp, acc_exp, base_alpha = [float(v) for v in x[:5]]
        aeff_cur = _compute_aeff_from_components(aligned, float(x[5]), algo) if optimize_w_mean else aeff
        base = np.empty(n, dtype=float)
        b = float(aeff_cur[0])
        for i in range(n):
            if active_mask[i]:
                alpha_1hz = min(0.5, max(1e-4, base_alpha * (float(spm[i]) / 60.0)))
                b = (1.0 - alpha_1hz) * b + alpha_1hz * float(aeff_cur[i])
            base[i] = max(b, base_min)
        aeff_ratio = np.clip(aeff_cur / base, ratio_min, ratio_max)

        v_boat = v_ref * ((spm / ref_spm) ** spm_exp) * (aeff_ratio ** acc_exp)
        watts = np.where(active_mask, np.clip(drag * (v_boat ** 3) * p_cal, 0.0, max_w), 0.0)
        pace = np.where(watts > 0, 500.0 * ((drag / np.maximum(watts, 1.0)) ** (1.0 / 3.0)), np.nan)
        speed = np.minimum(np.where(watts > 0, (watts / drag) ** (1.0 / 3.0), 0.0), 8.33)
        final_dist = float(np.sum(speed) - speed[0])

        loss = _compute_rowerrace_loss(sr_power, sr_pace, sr_final_dist, watts, pace, final_dist)
        return loss["total_loss"]

    # Point de départ 1 : constantes actuelles du .mc
    x0_curr_list = [
        np.clip(algo["POWER_CALIBRATION_FACTOR"], bounds[0][0], bounds[0][1]),
        np.clip(algo["CAL_REF_BOAT_SPEED_MS"], bounds[1][0], bounds[1][1]),
        np.clip(algo["CAL_SPM_EXP"], bounds[2][0], bounds[2][1]),
        np.clip(algo["CAL_ACCEL_EXP"], bounds[3][0], bounds[3][1]),
        np.clip(algo["AEFF_SESSION_BASE_ALPHA"], bounds[4][0], bounds[4][1]),
    ]
    if optimize_w_mean:
        x0_curr_list.append(np.clip(algo.get("DRIVE_MEAN_ACCEL_WEIGHT", 0.55), 0.0, 1.0))
    x0_curr = np.array(x0_curr_list, dtype=float)

    # Point de départ 2 : gain recalé sur puissance moyenne SmartRow + exposant SPM empirique
    p_mask = active_mask & np.isfinite(sr_power) & (sr_power > 0)
    raw_spm_p = drag * ((algo["CAL_REF_BOAT_SPEED_MS"] * ((spm[p_mask] / ref_spm) ** algo["CAL_SPM_EXP"])) ** 3)
    opt_gain_init = float(np.sum(raw_spm_p * sr_power[p_mask]) / max(float(np.sum(raw_spm_p ** 2)), 1e-6))
    x0_emp_list = [
        np.clip(opt_gain_init, bounds[0][0], bounds[0][1]),
        np.clip(algo["CAL_REF_BOAT_SPEED_MS"], bounds[1][0], bounds[1][1]),
        0.55,
        0.04,
        0.02,
    ]
    if optimize_w_mean:
        x0_emp_list.append(0.55)
    x0_emp = np.array(x0_emp_list, dtype=float)

    best_res = None
    for x0 in (x0_curr, x0_emp):
        res_powell = minimize(_objective, x0, method="Powell", bounds=bounds, options={"maxiter": 600, "ftol": 1e-5})
        res_lbfgs = minimize(_objective, res_powell.x, method="L-BFGS-B", bounds=bounds, options={"maxiter": 200})
        cand = res_lbfgs if res_lbfgs.fun <= res_powell.fun else res_powell
        if best_res is None or cand.fun < best_res.fun:
            best_res = cand

    opt_p_cal, opt_v_ref, opt_spm_exp, opt_acc_exp, opt_alpha = [float(v) for v in best_res.x[:5]]
    opt_w_mean = round(float(best_res.x[5]), 3) if optimize_w_mean else None

    # Arrondir aux précisions Monkey C puis évaluer la variante exacte telle qu'exécutée sur la montre
    opt_p_cal = round(opt_p_cal, 3)
    opt_v_ref = round(opt_v_ref, 3)
    opt_spm_exp = round(opt_spm_exp, 3)
    opt_acc_exp = round(opt_acc_exp, 3)
    opt_alpha = round(opt_alpha, 4)

    aeff_for_opt = _compute_aeff_from_components(aligned, opt_w_mean, algo) if opt_w_mean is not None else aeff

    opt_variant = _simulate_variant(
        aligned,
        aeff_for_opt,
        name="5. Recalibration FTMS optimisée (rowerrace.com)",
        power_cal_factor=opt_p_cal,
        ref_boat_speed=opt_v_ref,
        spm_exp=opt_spm_exp,
        accel_exp=opt_acc_exp,
        aeff_norm_mode="adaptive_ema",
        aeff_session_base_alpha=opt_alpha,
        handle_base_m=handle_base_m,
        handle_slope=handle_slope,
        force_form_factor=force_form_factor,
        algo=algo,
    )

    recommended_constants: Dict[str, float] = {
        "POWER_CALIBRATION_FACTOR": opt_p_cal,
        "CAL_REF_BOAT_SPEED_MS": opt_v_ref,
        "CAL_SPM_EXP": opt_spm_exp,
        "CAL_ACCEL_EXP": opt_acc_exp,
        "AEFF_SESSION_BASE_ALPHA": opt_alpha,
    }
    if opt_w_mean is not None:
        recommended_constants["DRIVE_MEAN_ACCEL_WEIGHT"] = opt_w_mean
        opt_variant["params"]["DRIVE_MEAN_ACCEL_WEIGHT"] = opt_w_mean
    if "sr_stroke_length_cm" in aligned.columns:
        recommended_constants["HANDLE_LEN_BASE_M"] = round(handle_base_m, 2)
        recommended_constants["HANDLE_LEN_SLOPE"] = round(handle_slope, 3)
    if "sr_stroke_quality_pct" in aligned.columns:
        recommended_constants["FORCE_FORM_FACTOR"] = round(force_form_factor, 3)

    ab_variant = _optimize_ab_drive_tilt_candidate(
        aligned,
        aeff_for_opt,
        recommended_constants,
        algo,
        handle_base_m=handle_base_m,
        handle_slope=handle_slope,
        force_form_factor=force_form_factor,
    )
    eff_hr_profile = (
        hr_profile
        if hr_profile is not None
        else resolve_hr_profile([], [aligned])
    )
    ab_hr_variant = _optimize_ab_hr_candidate(
        aligned,
        aeff_for_opt,
        recommended_constants,
        algo,
        eff_hr_profile,
    )
    ab_impulse_variant = _optimize_ab_impulse_absolute_candidate(
        aligned,
        aeff_for_opt,
        algo,
        handle_base_m=handle_base_m,
        force_form_factor=force_form_factor,
    )

    return {
        "converged": bool(best_res.success),
        "optimizer_loss": float(best_res.fun),
        "recommended_constants": recommended_constants,
        "variant": opt_variant,
        "ab_variant": ab_variant,
        "ab_hr_variant": ab_hr_variant,
        "ab_impulse_variant": ab_impulse_variant,
    }


def simulate_wrist_improvements(
    aligned: pd.DataFrame,
    algo: Optional[Dict[str, float]] = None,
    *,
    hr_profile: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """
    Exécute la batterie de simulations Avant / Après et l'optimisation FTMS complète
    pour recalibrer la montre Garmin autonome sur la vérité terrain SmartRow.
    """
    c = algo if algo is not None else CURRENT_ALGO
    required = {"gm_spm", "gm_power_w", "sr_power_w", "sr_pace_s", "sr_distance_m_tared"}
    if not required.issubset(aligned.columns):
        return {"status": "skipped", "reason": "Colonnes insuffisantes pour la simulation."}

    aeff, aeff_reconstruct_info = _extract_direct_or_reconstructed_aeff(aligned, algo=c)

    # Diagnostic de la corrélation entre aEff et la vraie puissance SmartRow
    spm_col = "gm_wrist_spm" if ("gm_wrist_spm" in aligned.columns and int((aligned["gm_wrist_spm"] >= c["MIN_SPM"]).sum()) >= 5) else "gm_spm"
    mask = (
        np.isfinite(aligned["sr_power_w"])
        & (aligned["sr_power_w"] > 0)
        & np.isfinite(aligned["gm_power_w"])
        & (aligned["gm_power_w"] > 0)
        & np.isfinite(aligned[spm_col])
        & (aligned[spm_col] >= c["MIN_SPM"])
    )
    if int(mask.sum()) < 5:
        return {"status": "skipped", "reason": "Points valides insuffisants pour la simulation."}

    def _safe_r(x: np.ndarray, y: np.ndarray) -> float:
        if len(x) < 3 or np.std(x) < 1e-9 or np.std(y) < 1e-9:
            return float("nan")
        return float(pearsonr(x, y)[0])

    r_aeff_sr_power = _safe_r(aeff[mask], aligned["sr_power_w"].to_numpy()[mask])
    r_aeff_gm_power = _safe_r(aeff[mask], aligned["gm_power_w"].to_numpy()[mask])
    r_spm_sr_power = _safe_r(aligned[spm_col].to_numpy()[mask], aligned["sr_power_w"].to_numpy()[mask])
    sensor_correlations = _compute_sensor_correlations(aligned, mask)
    eff_hr_profile = hr_profile if hr_profile is not None else resolve_hr_profile([], [aligned])
    _, active_mask_hr = _extract_effective_spm(aligned, c)
    hr_diag = compute_heart_rate_diagnostics(aligned, active_mask_hr, eff_hr_profile)

    # Facteur de calibration empirique optimal sur cette séance (à paramètres actuels)
    sr_p_mean = float(aligned["sr_power_w"][mask].mean())
    gm_p_mean = float(aligned["gm_power_w"][mask].mean())
    scale_only = c["POWER_CALIBRATION_FACTOR"] * (sr_p_mean / gm_p_mean)

    # Facteur de calibration optimal lorsque aEff est neutralisé (aEff_ratio ~ 1)
    spm_arr = np.clip(aligned["gm_spm"].to_numpy()[mask], c["MIN_SPM"], c["MAX_SPM"])
    raw_spm_model = c["ERG_DRAG_CONST"] * (
        (c["CAL_REF_BOAT_SPEED_MS"] * ((spm_arr / c["CAL_REF_SPM"]) ** c["CAL_SPM_EXP"])) ** 3
    )
    opt_cal_spm_only = float(np.sum(raw_spm_model * aligned["sr_power_w"].to_numpy()[mask]) / np.sum(raw_spm_model ** 2))

    # Estimation exposant SPM optimal en log-log sur SmartRow (P ~ SPM^k => CAL_SPM_EXP = k/3)
    sr_spm_arr = aligned["sr_spm"].to_numpy()[mask] if "sr_spm" in aligned else spm_arr
    sr_pow_arr = aligned["sr_power_w"].to_numpy()[mask]
    spm_valid = np.isfinite(sr_spm_arr) & (sr_spm_arr > 0)
    if int(spm_valid.sum()) >= 3 and np.std(sr_spm_arr[spm_valid]) > 1e-9:
        log_slope_sr, _ = np.polyfit(np.log(sr_spm_arr[spm_valid] / c["CAL_REF_SPM"]), np.log(sr_pow_arr[spm_valid]), 1)
    else:
        log_slope_sr = float("nan")

    sr_len_mean_m: Optional[float] = None
    if "sr_stroke_length_cm" in aligned:
        len_vals = aligned["sr_stroke_length_cm"][mask].dropna()
        len_vals = len_vals[len_vals > 0]
        if len(len_vals) > 0:
            sr_len_mean_m = float(len_vals.mean()) / 100.0

    sr_q_mean: Optional[float] = None
    if "sr_stroke_quality_pct" in aligned:
        q_vals = aligned["sr_stroke_quality_pct"][mask].dropna()
        q_vals = q_vals[q_vals > 0]
        if len(q_vals) > 0:
            sr_q_mean = float(q_vals.mean()) / 100.0

    eff_handle_base_m = round(sr_len_mean_m, 2) if sr_len_mean_m is not None else c["HANDLE_LEN_BASE_M"]
    eff_form_factor = round(sr_q_mean, 3) if sr_q_mean is not None else c["FORCE_FORM_FACTOR"]

    # Baseline brute : les données réellement enregistrées dans garmin.fit (Avant ajustement)
    raw_gm_metrics: Dict[str, Any] = {}
    for k, sr_col, gm_col, igz in [
        ("power_w", "sr_power_w", "gm_power_w", True),
        ("pace_s", "sr_pace_s", "gm_pace_s", True),
        ("distance_m", "sr_distance_m_tared", "gm_distance_m_tared", False),
        ("stroke_work_j", "sr_stroke_work_j", "gm_stroke_work_j", True),
        ("peak_force_n", "sr_peak_force_n", "gm_peak_force_n", True),
        ("stroke_length_cm", "sr_stroke_length_cm", "gm_stroke_length_cm", True),
    ]:
        if sr_col in aligned.columns and gm_col in aligned.columns:
            st = compute_pair_stats(
                aligned[sr_col].to_numpy(dtype=float),
                aligned[gm_col].to_numpy(dtype=float),
                ignore_zeros=igz,
            )
            if st:
                raw_gm_metrics[k] = st

    final_dist_sr = float(aligned["sr_distance_m_tared"].iloc[-1])
    final_dist_gm = float(aligned["gm_distance_m_tared"].iloc[-1]) if "gm_distance_m_tared" in aligned else float("nan")
    raw_loss = _compute_rowerrace_loss(
        aligned["sr_power_w"].to_numpy(dtype=float),
        aligned["sr_pace_s"].to_numpy(dtype=float),
        final_dist_sr,
        aligned["gm_power_w"].to_numpy(dtype=float),
        aligned["gm_pace_s"].to_numpy(dtype=float) if "gm_pace_s" in aligned else np.full(len(aligned), np.nan),
        final_dist_gm if np.isfinite(final_dist_gm) else 0.0,
    )
    raw_garmin_baseline = {
        "name": "Brut garmin.fit (enregistré par la montre)",
        "loss": raw_loss,
        "metrics": raw_gm_metrics,
        "final_dist_sr_m": final_dist_sr,
        "final_dist_sim_m": final_dist_gm,
        "final_dist_err_m": final_dist_gm - final_dist_sr if np.isfinite(final_dist_gm) else float("nan"),
        "final_dist_err_pct": ((final_dist_gm - final_dist_sr) / final_dist_sr * 100.0) if (np.isfinite(final_dist_gm) and final_dist_sr > 0) else float("nan"),
    }

    opt_result = optimize_ftms_calibration(
        aligned,
        aeff,
        c,
        handle_base_m=eff_handle_base_m,
        handle_slope=c["HANDLE_LEN_SLOPE"],
        force_form_factor=eff_form_factor,
        hr_profile=eff_hr_profile,
    )

    use_impulse_current = float(c.get("CAL_IMPULSE_EXP", 0.0)) > 0.0 and _has_impulse_series(aligned)
    if use_impulse_current:
        v0_current = _simulate_variant(
            aligned, aeff,
            name="0. Actuel (WristRowerEstimator.mc)",
            power_cal_factor=c["POWER_CALIBRATION_FACTOR"],
            ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
            spm_exp=c["CAL_SPM_EXP"],
            accel_exp=0.0,
            aeff_norm_mode="impulse_absolute",
            impulse_series=_extract_impulse_series(aligned, c),
            impulse_ref=float(c.get("CAL_REF_IMPULSE_MS", 5.60)),
            impulse_exp=float(c.get("CAL_IMPULSE_EXP", 0.34)),
            handle_base_m=c["HANDLE_LEN_BASE_M"],
            handle_impulse_slope=float(c.get("HANDLE_LEN_IMPULSE_SLOPE", 0.066)),
            force_form_factor=c["FORCE_FORM_FACTOR"],
            algo=c,
        )
    else:
        v0_current = _simulate_variant(
            aligned, aeff,
            name="0. Actuel (WristRowerEstimator.mc)",
            power_cal_factor=c["POWER_CALIBRATION_FACTOR"],
            ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
            spm_exp=c["CAL_SPM_EXP"],
            accel_exp=c["CAL_ACCEL_EXP"],
            aeff_norm_mode="adaptive_ema",
            aeff_session_base_alpha=c["AEFF_SESSION_BASE_ALPHA"],
            handle_base_m=c["HANDLE_LEN_BASE_M"],
            handle_slope=c["HANDLE_LEN_SLOPE"],
            force_form_factor=c["FORCE_FORM_FACTOR"],
            algo=c,
        )

    variants = [
        v0_current,
        _simulate_variant(
            aligned, aeff,
            name=f"1. Gain seul recalé (POWER_CAL={opt_cal_spm_only:.3f})",
            power_cal_factor=round(opt_cal_spm_only, 3),
            ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
            spm_exp=c["CAL_SPM_EXP"],
            accel_exp=c["CAL_ACCEL_EXP"],
            aeff_norm_mode="adaptive_ema",
            aeff_session_base_alpha=c["AEFF_SESSION_BASE_ALPHA"],
            handle_base_m=c["HANDLE_LEN_BASE_M"],
            handle_slope=c["HANDLE_LEN_SLOPE"],
            force_form_factor=c["FORCE_FORM_FACTOR"],
            algo=c,
        ),
        _simulate_variant(
            aligned, aeff,
            name="2. Anti-dérive aEff (EMA adaptative + ACCEL_EXP=0.06)",
            power_cal_factor=round(opt_cal_spm_only, 3),
            ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
            spm_exp=c["CAL_SPM_EXP"],
            accel_exp=0.06,
            aeff_norm_mode="adaptive_ema",
            aeff_session_base_alpha=0.02,
            handle_base_m=c["HANDLE_LEN_BASE_M"],
            handle_slope=c["HANDLE_LEN_SLOPE"],
            force_form_factor=c["FORCE_FORM_FACTOR"],
            algo=c,
        ),
        _simulate_variant(
            aligned, aeff,
            name=f"3. Ablation SPM pur (ACCEL_EXP=0.00, POWER_CAL={opt_cal_spm_only:.3f})",
            power_cal_factor=round(opt_cal_spm_only, 3),
            ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
            spm_exp=c["CAL_SPM_EXP"],
            accel_exp=0.00,
            aeff_norm_mode="raw",
            handle_base_m=eff_handle_base_m,
            handle_slope=0.000,
            force_form_factor=eff_form_factor,
            algo=c,
        ),
        _simulate_variant(
            aligned, aeff,
            name="4. Combinaison complète (EMA aEff + ACCEL_EXP=0.06 + Bioméca)",
            power_cal_factor=round(opt_cal_spm_only, 3),
            ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
            spm_exp=c["CAL_SPM_EXP"],
            accel_exp=0.06,
            aeff_norm_mode="adaptive_ema",
            aeff_session_base_alpha=0.02,
            handle_base_m=eff_handle_base_m,
            handle_slope=0.008,
            force_form_factor=eff_form_factor,
            algo=c,
        ),
        opt_result["variant"],
    ]
    if opt_result.get("ab_variant") is not None:
        variants.append(opt_result["ab_variant"])
    if opt_result.get("ab_hr_variant") is not None:
        variants.append(opt_result["ab_hr_variant"])
    if opt_result.get("ab_impulse_variant") is not None:
        variants.append(opt_result["ab_impulse_variant"])

    return {
        "status": "ok",
        "raw_garmin_baseline": raw_garmin_baseline,
        "hr_diagnostics": hr_diag,
        "aeff_stats": {
            "mean": float(np.mean(aeff)),
            "std": float(np.std(aeff)),
            "min": float(np.min(aeff)),
            "p10": float(np.percentile(aeff, 10)),
            "p50": float(np.percentile(aeff, 50)),
            "p90": float(np.percentile(aeff, 90)),
            "max": float(np.max(aeff)),
            "r_aeff_vs_sr_power": r_aeff_sr_power,
            "r_aeff_vs_gm_power": r_aeff_gm_power,
            "r_spm_vs_sr_power": r_spm_sr_power,
            "sensor_correlations": sensor_correlations,
            "sr_log_power_vs_spm_slope": float(log_slope_sr),
            "sr_mean_length_m": sr_len_mean_m,
            "sr_mean_form_factor": sr_q_mean,
            "opt_cal_scale_only": float(scale_only),
            "opt_cal_spm_only": float(opt_cal_spm_only),
            **aeff_reconstruct_info,
        },
        "calibration": {
            "converged": opt_result["converged"],
            "optimizer_loss": opt_result["optimizer_loss"],
            "raw_garmin_loss": raw_loss["total_loss"],
            "current_mc_loss": variants[0]["loss"]["total_loss"],
            "current_constants": {k: c[k] for k in opt_result["recommended_constants"] if k in c},
            "recommended_constants": opt_result["recommended_constants"],
        },
        "variants": variants,
    }


# =============================================================================
# Affichage console formaté
# =============================================================================
def _fmt(v: Optional[float], dec: int = 2) -> str:
    if v is None or not np.isfinite(v):
        return "N/A"
    return f"{v:.{dec}f}"


def print_report(
    sr_meta: Dict[str, Any],
    gm_meta: Dict[str, Any],
    sync_info: Dict[str, Any],
    applied_lag_s: int,
    metrics: Dict[str, Any],
    sim: Dict[str, Any],
    estimator_meta: Optional[Dict[str, Any]] = None,
    applied_changes: Optional[Dict[str, Tuple[float, float]]] = None,
    replay_25hz: Optional[Dict[str, Any]] = None,
    show_apply_hint: bool = True,
) -> None:
    print("=" * 94)
    print("RECALIBRATION FTMS GARMIN AUTONOME (rowerrace.com) SUR RÉFÉRENCE SMARTROW")
    print("  Référence (vérité terrain juste) : SmartRow")
    print("  Données à ajuster (sans rameur)  : Garmin (WristRowerEstimator.mc)")
    print("=" * 94)

    print("\n[1] SOURCES DE DONNÉES & CONSTANTES MONTRE")
    sr_dt_str = f", dt={sr_meta['median_dt_s']:.1f}s" if sr_meta.get("median_dt_s") is not None and np.isfinite(sr_meta["median_dt_s"]) else ""
    print(f"  SmartRow (réf.) : {sr_meta['path']} ({sr_meta['format']}, {sr_meta['rows']} lignes{sr_dt_str}, {sr_meta['duration_s']:.0f}s)")
    print(f"                    {sr_meta['start_utc']} -> {sr_meta['end_utc']} | Dist={sr_meta['raw_total_distance_m']} m | Coups={sr_meta['raw_total_strokes']}")
    derived_sr = [f"{k} ({v})" for k, v in sr_meta.get("columns_mapped", {}).items() if str(v).startswith("derived:")]
    if derived_sr:
        print(f"                    Métriques dérivées : {', '.join(derived_sr)}")
    print(f"  Garmin (à cal.) : {gm_meta['path']} ({gm_meta['format']}, {gm_meta['rows']} lignes, dt={gm_meta['median_dt_s']}s, {gm_meta['duration_s']:.0f}s)")
    print(f"                    {gm_meta['start_utc']} -> {gm_meta['end_utc']} | Dist={gm_meta['raw_total_distance_m']} m | Coups={gm_meta['raw_total_strokes']}")
    if estimator_meta is not None:
        c = estimator_meta.get("constants", {})
        print(
            f"  Estimateur .mc  : {estimator_meta['path']} ({estimator_meta['status']}, "
            f"{estimator_meta['parsed_count']} constantes lues)"
        )
        print(
            f"                    POWER_CAL={c.get('POWER_CALIBRATION_FACTOR'):.3f} | "
            f"V_REF={c.get('CAL_REF_BOAT_SPEED_MS'):.3f} m/s | "
            f"SPM_EXP={c.get('CAL_SPM_EXP'):.3f} | "
            f"ACCEL_EXP={c.get('CAL_ACCEL_EXP'):.3f} | "
            f"EMA_ALPHA={c.get('AEFF_SESSION_BASE_ALPHA'):.4f}"
        )

    print("\n[2] SYNCHRONISATION TEMPORELLE")
    print(f"  Mode d'alignement : {sync_info.get('align_mode_used', 'utc')} (demandé : {sync_info.get('align_mode_requested', 'utc')})")
    print(f"  Décalage de démarrage brut (Garmin - SmartRow) : {sync_info['start_offset_gm_minus_sr_s']:+.1f} s")
    if sync_info.get("align_mode_used") == "relative":
        print(
            f"  [!] Recouvrement UTC insuffisant ({sync_info.get('utc_overlap_s', 0.0):.0f} s) : "
            f"recalage relatif t=0 appliqué (shift={sync_info.get('relative_shift_s', 0.0):+.1f} s)."
        )
    print(f"  Corrélation croisée sur '{sync_info['metric_used']}' (régime établi) :")
    print(f"    r(lag=0s) = {_fmt(sync_info['r_at_lag0_steady'], 4)} | best_lag = {sync_info['best_lag_s']:+d} s -> r = {_fmt(sync_info['r_at_best_lag_steady'], 4)}")
    if sync_info.get("lag_rejected_low_corr"):
        min_r = sync_info.get("min_corr_for_lag", 0.30)
        print(
            f"  [!] Corrélation faible (r < {min_r:.2f}) : décalage automatique ignoré (lag = 0 s conservé) "
            f"pour éviter un recalage bruité ; l'optimisation s'appuie aussi sur les bilans globaux."
        )
    print(f"  Décalage appliqué : {applied_lag_s:+d} s")

    print("\n[3] COMPARAISON GLOBALE PAR MÉTRIQUE (GRILLE 1 Hz ALIGNÉE)")
    header = f"  {'Métrique':<24} {'SR moy':>8} {'GM moy':>8} {'Biais':>8} {'MAE':>8} {'RMSE':>8} {'Err%':>7} {'r':>7} {'R²(NS)':>8}"
    print(header)
    print("  " + "-" * (len(header) - 2))
    for key, label, unit, _ in CANONICAL_METRICS:
        st = metrics["global"].get(key, {})
        name = f"{label} ({unit})"
        if st.get("status") != "ok":
            extra = ""
            if st.get("status") == "zero_only_on_one_source":
                extra = f" (SR={_fmt(st.get('sr_mean'),1)}, GM={_fmt(st.get('gm_mean'),1)})"
            print(f"  {name:<24} [{st.get('status', 'absent')}]{extra}")
            continue
        print(
            f"  {name:<24} {_fmt(st['sr_mean'],1):>8} {_fmt(st['gm_mean'],1):>8} "
            f"{st['bias']:>+8.2f} {_fmt(st['mae'],2):>8} {_fmt(st['rmse'],2):>8} "
            f"{_fmt(st['rel_err_pct'],1):>6}% {_fmt(st['pearson_r'],3):>7} {_fmt(st['r2_ns'],3):>8}"
        )

    print("\n[4] DÉRIVE CUMULÉE DANS LE TEMPS (RECALÉE À t=0 DE LA FENÊTRE COMMUNE)")
    for key, title in [("distance_m", "Distance (m)"), ("stroke_count", "Coups de rame (#)")]:
        d = metrics["drift"].get(key)
        if not d:
            continue
        print(f"  {title} — Dérive finale : {d['final_diff']:+.1f} ({d['final_diff_pct']:+.2f}%), taux : {d['drift_per_min']:+.2f}/min")
        for m in d["milestones"]:
            print(f"    {m['pct']:>3}% (t={m['t_s']:>5.0f}s) : SR={m['sr']:>7.1f} | GM={m['gm']:>7.1f} | Écart={m['diff']:>+7.1f} ({m['diff_pct']:>+6.2f}%)")

    print("\n[5] ANALYSE PAR PLAGES DE CADENCE (SMARTROW)")
    for bname, bdata in metrics["cadence_bands"].items():
        print(f"  Plage {bname:<10} (n={bdata['n_sec']} s) :")
        if bdata["n_sec"] < 3:
            print("    Données insuffisantes")
            continue
        for k, lbl in [("spm", "SPM"), ("power_w", "Puiss(W)"), ("pace_s", "Allure(s)"),
                       ("peak_force_n", "Force(N)"), ("stroke_work_j", "Travail(J)"), ("stroke_length_cm", "Long(cm)")]:
            st = bdata.get(k)
            if st:
                print(f"    {lbl:<10}: SR={st['sr_mean']:6.1f} | GM={st['gm_mean']:6.1f} | Biais={st['bias']:+6.2f} | MAE={st['mae']:6.2f} | RMSE={st['rmse']:6.2f}")

    print("\n[6] ÉVOLUTION PAR QUARTILES TEMPORELS (DÉTECTION DE DÉRIVE NON STATIONNAIRE)")
    for qname, qdata in metrics["time_quartiles"].items():
        p = qdata.get("power_w", {})
        s = qdata.get("spm", {})
        l = qdata.get("stroke_length_cm", {})
        print(
            f"  {qname} [{qdata['t_start_s']:>3.0f}s..{qdata['t_end_s']:>3.0f}s] : "
            f"SPM SR={_fmt(s.get('sr_mean'),1)} GM={_fmt(s.get('gm_mean'),1)} | "
            f"Puiss SR={_fmt(p.get('sr_mean'),1)} GM={_fmt(p.get('gm_mean'),1)} (Biais={_fmt(p.get('bias'),1)}) | "
            f"Long SR={_fmt(l.get('sr_mean'),1)} GM={_fmt(l.get('gm_mean'),1)}"
        )

    if sim.get("status") == "ok":
        ae = sim["aeff_stats"]
        aeff_src = ae.get("aeff_source", "reconstructed_from_power")
        src_title = "CAPTEURS POIGNET RÉELS" if aeff_src == "direct_wrist_sensor" else "_smoothedAEff RECONSTRUIT"
        print(f"\n[7] DIAGNOSTIC DE L'ÉTAT INTERNE ({src_title})")
        print(
            f"  aEff (m/s²) : moy={ae['mean']:.2f}, std={ae['std']:.2f}, "
            f"min={ae['min']:.2f}, p10={ae['p10']:.2f}, p50={ae['p50']:.2f}, p90={ae['p90']:.2f}, max={ae['max']:.2f}"
        )
        if ae.get("recentered_for_firmware_mismatch"):
            print(
                f"  [i] garmin.fit issu d'un gain/version différent du .mc actuel "
                f"(saturation directe={ae['direct_saturation_pct']:.0f}%) : aEff recentré sur sa médiane."
            )
        print(
            f"  Corrélations : r(aEff, Power_SR) = {ae['r_aeff_vs_sr_power']:+.3f} | "
            f"r(aEff, Power_GM) = {ae['r_aeff_vs_gm_power']:+.3f} | "
            f"r(SPM_GM, Power_SR) = {ae['r_spm_vs_sr_power']:+.3f}"
        )
        sensor_corrs = ae.get("sensor_correlations") or {}
        if sensor_corrs:
            print("  Matrice de corrélation capteurs poignet vs puissance SmartRow (sr_power_w) :")
            print(f"    {'Capteur':<22} {'r(vs SR_W)':>10} {'Moy':>10} {'Std':>10} {'N':>6}")
            print("    " + "-" * 62)
            for sname, sdata in sensor_corrs.items():
                print(
                    f"    {sname:<22} {_fmt(sdata.get('r_vs_sr_power'), 3):>10} "
                    f"{_fmt(sdata.get('mean'), 2):>10} {_fmt(sdata.get('std'), 2):>10} {int(sdata.get('n', 0)):>6}"
                )
        if replay_25hz and replay_25hz.get("status") == "ok":
            print(
                f"  Replay 25 Hz legacy         : {replay_25hz['n_samples']} éch. "
                f"({replay_25hz['est_rate_hz']:.1f} Hz, {replay_25hz['duration_s']:.0f}s) | "
                f"Coups={replay_25hz['strokes_detected']} | "
                f"SPM moy={_fmt(replay_25hz.get('mean_spm'), 1)} | "
                f"aEff moy={_fmt(replay_25hz.get('mean_aeff'), 2)} m/s² | "
                f"Imp moy={_fmt(replay_25hz.get('mean_impulse'), 2)} m/s | "
                f"Drive moy={_fmt(replay_25hz.get('mean_drive_ms'), 0)} ms"
            )
            r_horiz = replay_25hz.get("horizontal_signed")
            if r_horiz and r_horiz.get("status") == "ok":
                print(
                    f"  Replay 25 Hz horiz_signed   : "
                    f"Coups={r_horiz['strokes_detected']} | "
                    f"SPM moy={_fmt(r_horiz.get('mean_spm'), 1)} | "
                    f"aEff moy={_fmt(r_horiz.get('mean_aeff'), 2)} m/s² | "
                    f"Imp moy={_fmt(r_horiz.get('mean_impulse'), 2)} m/s | "
                    f"Drive moy={_fmt(r_horiz.get('mean_drive_ms'), 0)} ms"
                )
        len_str = f"{ae['sr_mean_length_m']*100:.1f} cm" if ae.get("sr_mean_length_m") is not None else "N/A"
        ff_str = f"{ae['sr_mean_form_factor']:.3f}" if ae.get("sr_mean_form_factor") is not None else "N/A"
        print(
            f"  Paramètres empiriques SmartRow : pente log(P)/log(SPM) = {_fmt(ae['sr_log_power_vs_spm_slope'], 2)} | "
            f"Longueur moy = {len_str} | Facteur de forme = {ff_str}"
        )
        hr_d = sim.get("hr_diagnostics")
        if hr_d and hr_d.get("present"):
            hp = hr_d.get("hr_profile", {})
            print(
                f"  Diagnostic Cardio (Garmin) : couv={hr_d['coverage_pct']:.0f}% | "
                f"FC min/moy/max = {hr_d['min_bpm']:.0f}/{hr_d['mean_bpm']:.1f}/{hr_d['max_bpm']:.0f} bpm "
                f"(%HRR moy={hr_d['mean_hrr_pct']:.1f}%, profil {hp.get('hr_rest_bpm', 60):.0f}..{hp.get('hr_max_bpm', 190):.0f} bpm)"
            )
            print(
                f"    Corrélation FC vs Puissance SR : r(lag=0s) = {_fmt(hr_d.get('r_hr_vs_sr_power'), 3)} | "
                f"lag physio opt = +{int(hr_d.get('best_hr_lag_s', 0))}s (r = {_fmt(hr_d.get('r_hr_vs_sr_power_best_lag'), 3)}) | "
                f"Dérive FC (1er->3e tiers) = {_fmt(hr_d.get('cardiac_drift_bpm'), 1)} bpm "
                f"(W/bpm : {_fmt(hr_d.get('efficiency_w_per_bpm_drift_pct'), 1)}%)"
            )
            sr_gm_hr = hr_d.get("sr_vs_gm_hr")
            if sr_gm_hr:
                print(
                    f"    Comparaison FC SmartRow vs Garmin : SR={sr_gm_hr['sr_mean']:.1f} | GM={sr_gm_hr['gm_mean']:.1f} bpm | "
                    f"Biais={sr_gm_hr['bias']:+.2f} | MAE={sr_gm_hr['mae']:.2f} | r={_fmt(sr_gm_hr.get('pearson_r'), 3)}"
                )
        elif hr_d is not None:
            print("  Diagnostic Cardio (Garmin) : absent ou couverture insuffisante (fallback sans cardio)")

        print("\n[8] SIMULATION AVANT / APRÈS DES VARIANTES FTMS (CIBLE : SMARTROW)")
        sh = f"  {'Variante':<56} {'P.Biais':>8} {'P.MAE':>7} {'P.RMSE':>7} {'All.MAE':>8} {'DistErr':>9} {'Loss':>7}"
        print(sh)
        print("  " + "-" * (len(sh) - 2))
        rows_to_print = []
        if "raw_garmin_baseline" in sim:
            rows_to_print.append(sim["raw_garmin_baseline"])
        rows_to_print.extend(sim["variants"])
        for v in rows_to_print:
            m = v["metrics"]
            p_bias = m.get("power_w", {}).get("bias", float("nan"))
            p_bias_str = f"{p_bias:>+8.1f}" if np.isfinite(p_bias) else f"{'N/A':>8}"
            d_err = v.get("final_dist_err_m", float("nan"))
            d_err_str = f"{d_err:>+8.1f}m" if np.isfinite(d_err) else f"{'N/A':>9}"
            loss_val = v.get("loss", {}).get("total_loss", float("nan"))
            print(
                f"  {v['name']:<56} "
                f"{p_bias_str} {_fmt(m.get('power_w', {}).get('mae'), 1):>7} {_fmt(m.get('power_w', {}).get('rmse'), 1):>7} "
                f"{_fmt(m.get('pace_s', {}).get('mae'), 2):>8} {d_err_str} {_fmt(loss_val, 3):>7}"
            )

        cal = sim.get("calibration")
        if cal:
            print("\n[9] RECALIBRATION FTMS RECOMMANDÉE POUR WristRowerEstimator.mc (rowerrace.com)")
            print(
                f"  Coût rowerrace.com : brut garmin.fit = {_fmt(cal.get('raw_garmin_loss'), 3)} | "
                f".mc actuel = {_fmt(cal.get('current_mc_loss'), 3)} -> optimisé = {_fmt(cal.get('optimizer_loss'), 3)}"
            )
            print(f"  {'Constante':<28} {'Actuel (.mc)':>14} {'Recalibré':>14} {'Écart':>12}")
            print("  " + "-" * 72)
            curr_c = cal.get("current_constants", {})
            rec_c = cal.get("recommended_constants", {})
            for k, new_v in rec_c.items():
                old_v = curr_c.get(k)
                dec = 4 if k == "AEFF_SESSION_BASE_ALPHA" else (2 if k == "HANDLE_LEN_BASE_M" else 3)
                old_str = f"{old_v:.{dec}f}" if old_v is not None else "N/A"
                diff_str = f"{(new_v - old_v):+.{dec}f}" if old_v is not None else "N/A"
                print(f"  {k:<28} {old_str:>14} {new_v:>14.{dec}f} {diff_str:>12}")

            print("\n  Bloc Monkey C prêt à appliquer (garmin/source/WristRowerEstimator.mc) :")
            for k, new_v in rec_c.items():
                vis = "public" if k in ("POWER_CALIBRATION_FACTOR", "FORCE_FORM_FACTOR") else "private"
                dec = 4 if k == "AEFF_SESSION_BASE_ALPHA" else (2 if k == "HANDLE_LEN_BASE_M" else 3)
                print(f"    {vis} static const {k:<25} = {new_v:.{dec}f}f;")

            if applied_changes is not None:
                print(f"\n  [OK] --apply activé : {len(applied_changes)} constante(s) mise(s) à jour dans WristRowerEstimator.mc.")
            elif show_apply_hint:
                print("\n  [i] Exécutez avec --apply pour écrire automatiquement ces constantes dans WristRowerEstimator.mc.")


# =============================================================================
# Découverte, appariement et agrégation multi-couples (data/)
# =============================================================================
_FILENAME_DT_RE = re.compile(
    r"(?<!\d)(\d{4})[-_]?(\d{2})[-_]?(\d{2})[-_T]?(\d{2})[-_:]?(\d{2})(?:[-_:]?(\d{2}))?(?!\d)"
)


def _parse_datetime_from_filename(path: Path) -> Optional[pd.Timestamp]:
    """
    Extrait une date/heure depuis le nom de fichier en repli.
    Supporte notamment :
      - smartRow-20261214-1939.fit / garmin-20261214-1939.fit
      - smartRow-202612141939.fit  / garmin-202612141939.fit
      - WaterRower_2026-12-14_19-39.fit / Garmin_2026-12-14_19-39.fit
    """
    m = _FILENAME_DT_RE.search(path.stem)
    if not m:
        return None
    year, month, day, hour, minute = [int(m.group(i)) for i in range(1, 6)]
    sec = int(m.group(6)) if m.group(6) is not None else 0
    try:
        return pd.Timestamp(year=year, month=month, day=day, hour=hour, minute=minute, second=sec, tz="UTC")
    except ValueError:
        return None


def _classify_data_file(path: Path) -> Optional[str]:
    """
    Classe un fichier de data/ :
      - 'reference' : préfixe smartRow* ou WaterRower* (insensible à la casse)
      - 'garmin'    : préfixe garmin* (insensible à la casse)
      - None        : ignoré
    """
    if not path.is_file():
        return None
    if path.suffix.lower() not in {".fit", ".csv"}:
        return None
    stem_low = path.stem.lower()
    if stem_low.startswith("smartrow") or stem_low.startswith("waterrower"):
        return "reference"
    if stem_low.startswith("garmin"):
        return "garmin"
    return None


def _load_candidate_file(path: Path, role: str) -> Dict[str, Any]:
    """
    Charge un fichier candidat (SmartRow/WaterRower ou Garmin) et détermine sa fenêtre temporelle
    en privilégiant l'horodatage interne FIT/CSV (start_utc/end_utc), avec repli sur le nom de fichier.
    """
    df: Optional[pd.DataFrame] = None
    meta: Optional[Dict[str, Any]] = None
    load_error: Optional[str] = None
    start_ts: Optional[pd.Timestamp] = None
    end_ts: Optional[pd.Timestamp] = None
    time_source = "unknown"

    try:
        if role == "reference":
            df, meta = load_smartrow(path)
        else:
            df, meta = load_garmin(path)
        if meta and meta.get("start_utc"):
            start_ts = pd.to_datetime(meta["start_utc"], utc=True, errors="coerce")
            if pd.isna(start_ts):
                start_ts = None
            else:
                time_source = "internal_utc"
        if meta and meta.get("end_utc"):
            end_ts = pd.to_datetime(meta["end_utc"], utc=True, errors="coerce")
            if pd.isna(end_ts):
                end_ts = None
    except Exception as exc:
        load_error = str(exc)

    if start_ts is None:
        fn_ts = _parse_datetime_from_filename(path)
        if fn_ts is not None:
            start_ts = fn_ts
            end_ts = fn_ts
            time_source = "filename"

    return {
        "path": path,
        "role": role,
        "df": df,
        "meta": meta,
        "start_ts": start_ts,
        "end_ts": end_ts,
        "time_source": time_source,
        "load_error": load_error,
    }


def discover_session_pairs(
    data_dir: Path,
    tolerance_min: float = 15.0,
) -> Dict[str, Any]:
    """
    Scanne un répertoire (ex. data/) et apparie en 1-à-1 chaque fichier de référence
    (smartRow* / WaterRower*) avec son fichier Garmin (garmin*) correspondant à la même
    date/heure (dans tolerance_min minutes), triés par ordre chronologique.
    """
    if not data_dir.exists() or not data_dir.is_dir():
        raise FileNotFoundError(f"Répertoire de données introuvable : {data_dir}")

    ref_items: List[Dict[str, Any]] = []
    gm_items: List[Dict[str, Any]] = []
    ignored_files: List[Dict[str, str]] = []

    for entry in sorted(data_dir.iterdir(), key=lambda p: p.name.lower()):
        if not entry.is_file():
            continue
        role = _classify_data_file(entry)
        if role is None:
            ignored_files.append({"path": str(entry), "reason": "préfixe ou extension non pris en charge"})
            continue
        item = _load_candidate_file(entry, role)
        if item["load_error"] is not None or item["df"] is None or item["meta"] is None:
            ignored_files.append({"path": str(entry), "reason": f"erreur de lecture : {item['load_error']}"})
            continue
        if item["start_ts"] is None:
            ignored_files.append({"path": str(entry), "reason": "horodatage introuvable (interne et nom de fichier)"})
            continue
        if role == "reference":
            ref_items.append(item)
        else:
            gm_items.append(item)

    tol_s = max(0.0, float(tolerance_min) * 60.0)
    candidates: List[Tuple[int, float, float, int, int]] = []
    for ri, r_item in enumerate(ref_items):
        r_start: pd.Timestamp = r_item["start_ts"]
        r_end: pd.Timestamp = r_item["end_ts"] if r_item["end_ts"] is not None else r_start
        for gi, g_item in enumerate(gm_items):
            g_start: pd.Timestamp = g_item["start_ts"]
            g_end: pd.Timestamp = g_item["end_ts"] if g_item["end_ts"] is not None else g_start
            start_diff_s = abs(float((g_start - r_start).total_seconds()))
            overlap_s = max(0.0, float((min(r_end, g_end) - max(r_start, g_start)).total_seconds()))
            if start_diff_s <= tol_s:
                has_overlap_rank = 0 if overlap_s > 0.0 else 1
                candidates.append((has_overlap_rank, start_diff_s, -overlap_s, ri, gi))

    candidates.sort()
    used_ref: set[int] = set()
    used_gm: set[int] = set()
    pairs: List[Dict[str, Any]] = []

    for _, start_diff_s, neg_overlap_s, ri, gi in candidates:
        if ri in used_ref or gi in used_gm:
            continue
        used_ref.add(ri)
        used_gm.add(gi)
        r_item = ref_items[ri]
        g_item = gm_items[gi]
        pairs.append(
            {
                "start_ts": r_item["start_ts"],
                "start_utc": r_item["start_ts"].isoformat(),
                "start_diff_s": float(start_diff_s),
                "overlap_s": float(-neg_overlap_s),
                "time_source": f"{r_item['time_source']}/{g_item['time_source']}",
                "sr_path": r_item["path"],
                "gm_path": g_item["path"],
                "sr_df": r_item["df"],
                "sr_meta": r_item["meta"],
                "gm_df": g_item["df"],
                "gm_meta": g_item["meta"],
            }
        )

    pairs.sort(key=lambda p: (p["start_ts"], p["sr_path"].name.lower()))

    unmatched_ref = [
        {"path": str(ref_items[i]["path"]), "start_utc": ref_items[i]["start_ts"].isoformat()}
        for i in range(len(ref_items))
        if i not in used_ref
    ]
    unmatched_gm = [
        {"path": str(gm_items[i]["path"]), "start_utc": gm_items[i]["start_ts"].isoformat()}
        for i in range(len(gm_items))
        if i not in used_gm
    ]

    return {
        "data_dir": str(data_dir),
        "tolerance_min": float(tolerance_min),
        "pairs": pairs,
        "unmatched_reference": unmatched_ref,
        "unmatched_garmin": unmatched_gm,
        "ignored_files": ignored_files,
    }


def print_discovery_summary(discovery: Dict[str, Any]) -> None:
    print("=" * 94)
    print(f"DÉCOUVERTE ET APPARIEMENT MULTI-COUPLES — {discovery['data_dir']}")
    print(f"  Tolérance d'appariement : ±{discovery['tolerance_min']:.1f} min | Tri : chronologique (date/heure)")
    print("=" * 94)
    pairs = discovery["pairs"]
    print(f"\n[0] COUPLES RETENUS ({len(pairs)})")
    if not pairs:
        print("  Aucun couple (smartRow*/WaterRower*, garmin*) apparié.")
    else:
        hdr = f"  {'#':>2}  {'Début (UTC)':<22} {'Référence':<28} {'Garmin':<26} {'Δdéb':>6} {'Chev.':>6}"
        print(hdr)
        print("  " + "-" * (len(hdr) - 2))
        for idx, p in enumerate(pairs, start=1):
            start_lbl = p["start_utc"][:19].replace("T", " ")
            print(
                f"  {idx:>2}  {start_lbl:<22} {p['sr_path'].name:<28} {p['gm_path'].name:<26} "
                f"{p['start_diff_s']:>5.0f}s {p['overlap_s']:>5.0f}s"
            )

    if discovery["unmatched_reference"] or discovery["unmatched_garmin"] or discovery["ignored_files"]:
        print("\n  Fichiers non appariés / ignorés :")
        for u in discovery["unmatched_reference"]:
            print(f"    - [Réf. non appariée]   {u['path']} (début={u['start_utc']})")
        for u in discovery["unmatched_garmin"]:
            print(f"    - [Garmin non apparié]  {u['path']} (début={u['start_utc']})")
        for ig in discovery["ignored_files"]:
            print(f"    - [Ignoré]              {ig['path']} ({ig['reason']})")


def _aggregate_variant_results(
    name: str,
    per_session_variants: List[Dict[str, Any]],
    weights: List[float],
    params: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """
    Agrège les résultats d'une même variante FTMS sur plusieurs séances indépendantes :
      - total_loss : moyenne pondérée par la durée active de chaque séance
      - métriques puissance / allure : moyenne pondérée par le nombre de points actifs
      - erreur de distance finale : somme et moyenne pondérée sur l'ensemble des séances
    """
    w_arr = np.array(weights, dtype=float)
    w_sum = float(np.sum(w_arr)) if len(w_arr) > 0 else 0.0
    if w_sum <= 0.0:
        w_arr = np.ones(len(per_session_variants), dtype=float)
        w_sum = float(np.sum(w_arr))

    def _wavg(vals: List[float], w_list: List[float]) -> float:
        num = 0.0
        den = 0.0
        for v, w in zip(vals, w_list):
            if v is not None and np.isfinite(v) and w > 0:
                num += float(v) * float(w)
                den += float(w)
        return (num / den) if den > 0 else float("nan")

    def _wrmse(rmses: List[float], w_list: List[float]) -> float:
        num = 0.0
        den = 0.0
        for r, w in zip(rmses, w_list):
            if r is not None and np.isfinite(r) and w > 0:
                num += (float(r) ** 2) * float(w)
                den += float(w)
        return math.sqrt(num / den) if den > 0 else float("nan")

    loss_keys = ("total_loss", "power_mae_w", "power_bias_w", "pace_mae_s", "dist_err_pct")
    agg_loss = {
        k: _wavg([float(v.get("loss", {}).get(k, float("nan"))) for v in per_session_variants], weights)
        for k in loss_keys
    }

    agg_metrics: Dict[str, Any] = {}
    for metric_key in ("power_w", "pace_s", "distance_m"):
        sub_stats = [v.get("metrics", {}).get(metric_key) for v in per_session_variants]
        present = [(st, w) for st, w in zip(sub_stats, weights) if st]
        if not present:
            continue
        m_weights = [float(st.get("n", w)) for st, w in present]
        agg_metrics[metric_key] = {
            "n": int(sum(int(st.get("n", 0)) for st, _ in present)),
            "bias": _wavg([float(st.get("bias", float("nan"))) for st, _ in present], m_weights),
            "mae": _wavg([float(st.get("mae", float("nan"))) for st, _ in present], m_weights),
            "rmse": _wrmse([float(st.get("rmse", float("nan"))) for st, _ in present], m_weights),
        }

    sr_dists = [float(v.get("final_dist_sr_m", float("nan"))) for v in per_session_variants]
    sim_dists = [float(v.get("final_dist_sim_m", float("nan"))) for v in per_session_variants]
    valid_d = [(sd, gd) for sd, gd in zip(sr_dists, sim_dists) if np.isfinite(sd) and np.isfinite(gd)]
    tot_sr_dist = float(sum(sd for sd, _ in valid_d)) if valid_d else float("nan")
    tot_sim_dist = float(sum(gd for _, gd in valid_d)) if valid_d else float("nan")
    tot_dist_err = (tot_sim_dist - tot_sr_dist) if (np.isfinite(tot_sr_dist) and np.isfinite(tot_sim_dist)) else float("nan")
    tot_dist_err_pct = (
        (tot_dist_err / tot_sr_dist * 100.0)
        if (np.isfinite(tot_dist_err) and np.isfinite(tot_sr_dist) and tot_sr_dist > 0)
        else float("nan")
    )

    out: Dict[str, Any] = {
        "name": name,
        "loss": agg_loss,
        "metrics": agg_metrics,
        "final_dist_sr_m": tot_sr_dist,
        "final_dist_sim_m": tot_sim_dist,
        "final_dist_err_m": tot_dist_err,
        "final_dist_err_pct": tot_dist_err_pct,
        "per_session_losses": [float(v.get("loss", {}).get("total_loss", float("nan"))) for v in per_session_variants],
    }
    if params is not None:
        out["params"] = params
    return out


def optimize_ftms_calibration_multi(
    sessions: List[Dict[str, Any]],
    algo: Dict[str, float],
    *,
    handle_base_m: float,
    handle_slope: float,
    force_form_factor: float,
    hr_profile: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """
    Optimise les paramètres FTMS de WristRowerEstimator.mc conjointement sur l'ensemble des séances
    en minimisant la moyenne pondérée par durée active des coûts rowerrace.com de chaque séance.
    Chaque séance est simulée indépendamment (réinitialisation de l'EMA de session et de la distance tarée).
    """
    ratio_min = float(algo.get("AEFF_RATIO_MIN", 0.80))
    ratio_max = float(algo.get("AEFF_RATIO_MAX", 1.25))
    base_min = float(algo.get("AEFF_SESSION_BASE_MIN", 2.00))
    drag = float(algo["ERG_DRAG_CONST"])
    ref_spm = float(algo["CAL_REF_SPM"])
    max_w = float(algo["MAX_WATTS"])

    precomp: List[Dict[str, Any]] = []
    for s in sessions:
        aligned = s["aligned"]
        aeff = s["aeff"]
        spm, active_mask = _extract_effective_spm(aligned, algo)
        weight = max(1.0, float(int(active_mask.sum())))
        cadence_mistracked = False
        if "sr_spm" in aligned.columns and active_mask.any():
            sr_spm_arr = aligned["sr_spm"].to_numpy(dtype=float)[active_mask]
            gm_spm_arr = spm[active_mask]
            valid_c = np.isfinite(sr_spm_arr) & (sr_spm_arr > 5.0) & np.isfinite(gm_spm_arr) & (gm_spm_arr > 0.0)
            if valid_c.sum() >= 10:
                sr_m = float(np.mean(sr_spm_arr[valid_c]))
                gm_m = float(np.mean(gm_spm_arr[valid_c]))
                if abs(gm_m - sr_m) / max(sr_m, 1.0) > 0.25:
                    cadence_mistracked = True
        precomp.append(
            {
                "aligned": aligned,
                "aeff": aeff,
                "spm": spm,
                "active_mask": active_mask,
                "weight": weight,
                "n": len(spm),
                "sr_power": aligned["sr_power_w"].to_numpy(dtype=float),
                "sr_pace": aligned["sr_pace_s"].to_numpy(dtype=float),
                "sr_final_dist": float(aligned["sr_distance_m_tared"].iloc[-1]),
                "has_drive_components": _has_drive_components(aligned),
                "cadence_mistracked": cadence_mistracked,
            }
        )

    clean_precomp = [item for item in precomp if not item["cadence_mistracked"]]
    opt_precomp = clean_precomp if len(clean_precomp) >= 2 else precomp
    optimize_w_mean = any(item["has_drive_components"] for item in opt_precomp)
    total_weight = float(sum(item["weight"] for item in opt_precomp))

    bounds = [
        (0.25, 1.50),    # POWER_CALIBRATION_FACTOR
        (3.00, 4.80),    # CAL_REF_BOAT_SPEED_MS
        (0.15, 0.90),    # CAL_SPM_EXP
        (0.00, 0.35),    # CAL_ACCEL_EXP
        (0.002, 0.150),  # AEFF_SESSION_BASE_ALPHA
    ]
    if optimize_w_mean:
        bounds.append((0.00, 1.00))  # DRIVE_MEAN_ACCEL_WEIGHT

    def _objective(x: np.ndarray) -> float:
        p_cal, v_ref, spm_exp, acc_exp, base_alpha = [float(v) for v in x[:5]]
        w_mean = float(x[5]) if optimize_w_mean else None
        loss_sum = 0.0
        for item in opt_precomp:
            aeff_cur = (
                _compute_aeff_from_components(item["aligned"], w_mean, algo)
                if (w_mean is not None and item["has_drive_components"])
                else item["aeff"]
            )
            spm = item["spm"]
            active_mask = item["active_mask"]
            n = item["n"]
            base = np.empty(n, dtype=float)
            b = float(aeff_cur[0])
            for i in range(n):
                if active_mask[i]:
                    alpha_1hz = min(0.5, max(1e-4, base_alpha * (float(spm[i]) / 60.0)))
                    b = (1.0 - alpha_1hz) * b + alpha_1hz * float(aeff_cur[i])
                base[i] = max(b, base_min)
            aeff_ratio = np.clip(aeff_cur / base, ratio_min, ratio_max)

            v_boat = v_ref * ((spm / ref_spm) ** spm_exp) * (aeff_ratio ** acc_exp)
            watts = np.where(active_mask, np.clip(drag * (v_boat ** 3) * p_cal, 0.0, max_w), 0.0)
            pace = np.where(watts > 0, 500.0 * ((drag / np.maximum(watts, 1.0)) ** (1.0 / 3.0)), np.nan)
            speed = np.minimum(np.where(watts > 0, (watts / drag) ** (1.0 / 3.0), 0.0), 8.33)
            final_dist = float(np.sum(speed) - speed[0])

            loss_s = _compute_rowerrace_loss(
                item["sr_power"], item["sr_pace"], item["sr_final_dist"], watts, pace, final_dist
            )["total_loss"]
            loss_sum += item["weight"] * loss_s
        return loss_sum / max(total_weight, 1.0)

    x0_curr_list = [
        np.clip(algo["POWER_CALIBRATION_FACTOR"], bounds[0][0], bounds[0][1]),
        np.clip(algo["CAL_REF_BOAT_SPEED_MS"], bounds[1][0], bounds[1][1]),
        np.clip(algo["CAL_SPM_EXP"], bounds[2][0], bounds[2][1]),
        np.clip(algo["CAL_ACCEL_EXP"], bounds[3][0], bounds[3][1]),
        np.clip(algo["AEFF_SESSION_BASE_ALPHA"], bounds[4][0], bounds[4][1]),
    ]
    if optimize_w_mean:
        x0_curr_list.append(np.clip(algo.get("DRIVE_MEAN_ACCEL_WEIGHT", 0.55), 0.0, 1.0))
    x0_curr = np.array(x0_curr_list, dtype=float)

    num_gain = 0.0
    den_gain = 0.0
    for item in precomp:
        p_mask = item["active_mask"] & np.isfinite(item["sr_power"]) & (item["sr_power"] > 0)
        if p_mask.any():
            raw_spm_p = drag * ((algo["CAL_REF_BOAT_SPEED_MS"] * ((item["spm"][p_mask] / ref_spm) ** algo["CAL_SPM_EXP"])) ** 3)
            num_gain += float(np.sum(raw_spm_p * item["sr_power"][p_mask]))
            den_gain += float(np.sum(raw_spm_p ** 2))
    opt_gain_init = (num_gain / max(den_gain, 1e-6)) if den_gain > 0 else algo["POWER_CALIBRATION_FACTOR"]
    x0_emp_list = [
        np.clip(opt_gain_init, bounds[0][0], bounds[0][1]),
        np.clip(algo["CAL_REF_BOAT_SPEED_MS"], bounds[1][0], bounds[1][1]),
        0.55,
        0.04,
        0.02,
    ]
    if optimize_w_mean:
        x0_emp_list.append(0.55)
    x0_emp = np.array(x0_emp_list, dtype=float)

    best_res = None
    for x0 in (x0_curr, x0_emp):
        res_powell = minimize(_objective, x0, method="Powell", bounds=bounds, options={"maxiter": 600, "ftol": 1e-5})
        res_lbfgs = minimize(_objective, res_powell.x, method="L-BFGS-B", bounds=bounds, options={"maxiter": 200})
        cand = res_lbfgs if res_lbfgs.fun <= res_powell.fun else res_powell
        if best_res is None or cand.fun < best_res.fun:
            best_res = cand

    opt_p_cal = round(float(best_res.x[0]), 3)
    opt_v_ref = round(float(best_res.x[1]), 3)
    opt_spm_exp = round(float(best_res.x[2]), 3)
    opt_acc_exp = round(float(best_res.x[3]), 3)
    opt_alpha = round(float(best_res.x[4]), 4)
    opt_w_mean = round(float(best_res.x[5]), 3) if optimize_w_mean else None

    per_session_opt: List[Dict[str, Any]] = []
    weights = [item["weight"] for item in precomp]
    for item in precomp:
        aeff_for_opt = (
            _compute_aeff_from_components(item["aligned"], opt_w_mean, algo)
            if (opt_w_mean is not None and item["has_drive_components"])
            else item["aeff"]
        )
        per_session_opt.append(
            _simulate_variant(
                item["aligned"],
                aeff_for_opt,
                name="5. Recalibration FTMS optimisée globale (rowerrace.com)",
                power_cal_factor=opt_p_cal,
                ref_boat_speed=opt_v_ref,
                spm_exp=opt_spm_exp,
                accel_exp=opt_acc_exp,
                aeff_norm_mode="adaptive_ema",
                aeff_session_base_alpha=opt_alpha,
                handle_base_m=handle_base_m,
                handle_slope=handle_slope,
                force_form_factor=force_form_factor,
                algo=algo,
            )
        )

    recommended_constants: Dict[str, float] = {
        "POWER_CALIBRATION_FACTOR": opt_p_cal,
        "CAL_REF_BOAT_SPEED_MS": opt_v_ref,
        "CAL_SPM_EXP": opt_spm_exp,
        "CAL_ACCEL_EXP": opt_acc_exp,
        "AEFF_SESSION_BASE_ALPHA": opt_alpha,
    }
    if opt_w_mean is not None:
        recommended_constants["DRIVE_MEAN_ACCEL_WEIGHT"] = opt_w_mean
    if any("sr_stroke_length_cm" in item["aligned"].columns for item in precomp):
        recommended_constants["HANDLE_LEN_BASE_M"] = round(handle_base_m, 2)
        recommended_constants["HANDLE_LEN_SLOPE"] = round(handle_slope, 3)
    if any("sr_stroke_quality_pct" in item["aligned"].columns for item in precomp):
        recommended_constants["FORCE_FORM_FACTOR"] = round(force_form_factor, 3)

    agg_opt_variant = _aggregate_variant_results(
        "5. Recalibration FTMS optimisée globale (rowerrace.com)",
        per_session_opt,
        weights,
        params=dict(recommended_constants),
    )

    eff_hr_profile = (
        hr_profile
        if hr_profile is not None
        else resolve_hr_profile(
            [s.get("gm_meta") for s in sessions],
            [item["aligned"] for item in precomp],
        )
    )
    ab_hr_variant = _optimize_ab_hr_candidate_multi(
        precomp,
        recommended_constants,
        algo,
        eff_hr_profile,
    )
    ab_impulse_variant = _optimize_ab_impulse_absolute_candidate_multi(
        opt_precomp,
        algo,
        handle_base_m=handle_base_m,
        force_form_factor=force_form_factor,
    )

    # Promote impulse_absolute constants into recommended_constants (--apply) when active in .mc and superior
    opt_loss_final = float(best_res.fun)
    if (
        float(algo.get("CAL_IMPULSE_EXP", 0.0)) > 0.0
        and ab_impulse_variant is not None
        and ab_impulse_variant.get("params")
        and float(ab_impulse_variant.get("loss", {}).get("total_loss", float("inf")))
        < float(agg_opt_variant.get("loss", {}).get("total_loss", float("inf")))
    ):
        ip = ab_impulse_variant["params"]
        recommended_constants = {
            "POWER_CALIBRATION_FACTOR": round(float(ip["POWER_CALIBRATION_FACTOR"]), 3),
            "CAL_REF_BOAT_SPEED_MS": round(float(ip["CAL_REF_BOAT_SPEED_MS"]), 3),
            "CAL_SPM_EXP": round(float(ip["CAL_SPM_EXP"]), 3),
            "CAL_REF_IMPULSE_MS": round(float(ip["CAL_REF_IMPULSE_MS"]), 2),
            "CAL_IMPULSE_EXP": round(float(ip["CAL_IMPULSE_EXP"]), 3),
            "HANDLE_LEN_BASE_M": round(float(ip["HANDLE_LEN_BASE_M"]), 2),
            "HANDLE_LEN_IMPULSE_SLOPE": round(float(ip["HANDLE_LEN_IMPULSE_SLOPE"]), 3),
        }
        if any("sr_stroke_quality_pct" in item["aligned"].columns for item in precomp):
            recommended_constants["FORCE_FORM_FACTOR"] = round(force_form_factor, 3)
        opt_loss_final = float(ab_impulse_variant["loss"]["total_loss"])

    return {
        "converged": bool(best_res.success),
        "optimizer_loss": opt_loss_final,
        "recommended_constants": recommended_constants,
        "variant": agg_opt_variant,
        "per_session_variants": per_session_opt,
        "ab_hr_variant": ab_hr_variant,
        "ab_impulse_variant": ab_impulse_variant,
        "hr_profile": eff_hr_profile,
    }


def simulate_wrist_improvements_multi(
    session_results: List[Dict[str, Any]],
    algo: Optional[Dict[str, float]] = None,
    *,
    hr_profile: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """
    Agrège les simulations Avant / Après et exécute l'optimisation FTMS globale
    sur l'ensemble des séances valides appariées (pondération par durée active).
    """
    c = algo if algo is not None else CURRENT_ALGO
    valid_sessions: List[Dict[str, Any]] = []
    for sr in session_results:
        sim_s = sr.get("sim", {})
        if sim_s.get("status") != "ok":
            continue
        aligned = sr["aligned"]
        aeff, _ = _extract_direct_or_reconstructed_aeff(aligned, algo=c)
        _, active_mask = _extract_effective_spm(aligned, c)
        valid_sessions.append(
            {
                "sr_path": sr["sr_path"],
                "gm_path": sr["gm_path"],
                "gm_meta": sr.get("gm_meta"),
                "start_utc": sr["start_utc"],
                "applied_lag_s": sr["applied_lag_s"],
                "aligned": aligned,
                "aeff": aeff,
                "active_s": max(1, int(active_mask.sum())),
                "sim": sim_s,
            }
        )

    if not valid_sessions:
        return {"status": "skipped", "reason": "Aucune séance valide pour l'agrégation globale."}

    weights = [float(s["active_s"]) for s in valid_sessions]

    # Moyennes biomécaniques agrégées sur l'ensemble des séances
    len_vals: List[float] = []
    q_vals: List[float] = []
    num_spm_gain = 0.0
    den_spm_gain = 0.0
    for s in valid_sessions:
        aligned = s["aligned"]
        spm_s, active_mask = _extract_effective_spm(aligned, c)
        p_mask = active_mask & np.isfinite(aligned["sr_power_w"]) & (aligned["sr_power_w"] > 0)
        if p_mask.any():
            raw_spm_p = c["ERG_DRAG_CONST"] * (
                (c["CAL_REF_BOAT_SPEED_MS"] * ((spm_s[p_mask] / c["CAL_REF_SPM"]) ** c["CAL_SPM_EXP"])) ** 3
            )
            sr_p = aligned["sr_power_w"].to_numpy(dtype=float)[p_mask]
            num_spm_gain += float(np.sum(raw_spm_p * sr_p))
            den_spm_gain += float(np.sum(raw_spm_p ** 2))
        if "sr_stroke_length_cm" in aligned.columns:
            lv = aligned["sr_stroke_length_cm"][p_mask].dropna()
            lv = lv[lv > 0]
            len_vals.extend((lv / 100.0).tolist())
        if "sr_stroke_quality_pct" in aligned.columns:
            qv = aligned["sr_stroke_quality_pct"][p_mask].dropna()
            qv = qv[qv > 0]
            q_vals.extend((qv / 100.0).tolist())

    opt_cal_spm_only = (num_spm_gain / den_spm_gain) if den_spm_gain > 0 else c["POWER_CALIBRATION_FACTOR"]
    eff_handle_base_m = round(float(np.mean(len_vals)), 2) if len_vals else c["HANDLE_LEN_BASE_M"]
    eff_form_factor = round(float(np.mean(q_vals)), 3) if q_vals else c["FORCE_FORM_FACTOR"]

    # Baseline brute agrégée
    raw_baselines = [s["sim"]["raw_garmin_baseline"] for s in valid_sessions]
    agg_raw_baseline = _aggregate_variant_results(
        "Brut garmin.fit (enregistré par la montre)", raw_baselines, weights
    )

    # Optimisation globale conjointe
    eff_hr_profile = (
        hr_profile
        if hr_profile is not None
        else resolve_hr_profile(
            [s.get("gm_meta") for s in valid_sessions],
            [s["aligned"] for s in valid_sessions],
        )
    )
    opt_result = optimize_ftms_calibration_multi(
        valid_sessions,
        c,
        handle_base_m=eff_handle_base_m,
        handle_slope=c["HANDLE_LEN_SLOPE"],
        force_form_factor=eff_form_factor,
        hr_profile=eff_hr_profile,
    )

    # Variantes fixes évaluées avec les mêmes paramètres sur toutes les séances
    variant_specs = [
        (
            "0. Actuel (WristRowerEstimator.mc)",
            dict(
                power_cal_factor=c["POWER_CALIBRATION_FACTOR"],
                ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
                spm_exp=c["CAL_SPM_EXP"],
                accel_exp=c["CAL_ACCEL_EXP"],
                aeff_norm_mode="adaptive_ema",
                aeff_session_base_alpha=c["AEFF_SESSION_BASE_ALPHA"],
                handle_base_m=c["HANDLE_LEN_BASE_M"],
                handle_slope=c["HANDLE_LEN_SLOPE"],
                force_form_factor=c["FORCE_FORM_FACTOR"],
            ),
        ),
        (
            f"1. Gain seul recalé global (POWER_CAL={opt_cal_spm_only:.3f})",
            dict(
                power_cal_factor=round(opt_cal_spm_only, 3),
                ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
                spm_exp=c["CAL_SPM_EXP"],
                accel_exp=c["CAL_ACCEL_EXP"],
                aeff_norm_mode="adaptive_ema",
                aeff_session_base_alpha=c["AEFF_SESSION_BASE_ALPHA"],
                handle_base_m=c["HANDLE_LEN_BASE_M"],
                handle_slope=c["HANDLE_LEN_SLOPE"],
                force_form_factor=c["FORCE_FORM_FACTOR"],
            ),
        ),
        (
            "2. Anti-dérive aEff global (EMA adaptative + ACCEL_EXP=0.06)",
            dict(
                power_cal_factor=round(opt_cal_spm_only, 3),
                ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
                spm_exp=c["CAL_SPM_EXP"],
                accel_exp=0.06,
                aeff_norm_mode="adaptive_ema",
                aeff_session_base_alpha=0.02,
                handle_base_m=c["HANDLE_LEN_BASE_M"],
                handle_slope=c["HANDLE_LEN_SLOPE"],
                force_form_factor=c["FORCE_FORM_FACTOR"],
            ),
        ),
        (
            f"3. Ablation SPM pur global (ACCEL_EXP=0.00, POWER_CAL={opt_cal_spm_only:.3f})",
            dict(
                power_cal_factor=round(opt_cal_spm_only, 3),
                ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
                spm_exp=c["CAL_SPM_EXP"],
                accel_exp=0.00,
                aeff_norm_mode="raw",
                handle_base_m=eff_handle_base_m,
                handle_slope=0.000,
                force_form_factor=eff_form_factor,
            ),
        ),
        (
            "4. Combinaison complète globale (EMA aEff + Bioméca)",
            dict(
                power_cal_factor=round(opt_cal_spm_only, 3),
                ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
                spm_exp=c["CAL_SPM_EXP"],
                accel_exp=0.06,
                aeff_norm_mode="adaptive_ema",
                aeff_session_base_alpha=0.02,
                handle_base_m=eff_handle_base_m,
                handle_slope=0.008,
                force_form_factor=eff_form_factor,
            ),
        ),
    ]

    agg_variants: List[Dict[str, Any]] = []
    per_session_current_mc: List[Dict[str, Any]] = []
    use_impulse_current = float(c.get("CAL_IMPULSE_EXP", 0.0)) > 0.0
    for idx_v, (v_name, v_kwargs) in enumerate(variant_specs):
        if idx_v == 0 and use_impulse_current:
            per_s_v = []
            for s in valid_sessions:
                if _has_impulse_series(s["aligned"]):
                    per_s_v.append(
                        _simulate_variant(
                            s["aligned"],
                            s["aeff"],
                            name=v_name,
                            power_cal_factor=c["POWER_CALIBRATION_FACTOR"],
                            ref_boat_speed=c["CAL_REF_BOAT_SPEED_MS"],
                            spm_exp=c["CAL_SPM_EXP"],
                            accel_exp=0.0,
                            aeff_norm_mode="impulse_absolute",
                            impulse_series=_extract_impulse_series(s["aligned"], c),
                            impulse_ref=float(c.get("CAL_REF_IMPULSE_MS", 5.60)),
                            impulse_exp=float(c.get("CAL_IMPULSE_EXP", 0.34)),
                            handle_base_m=c["HANDLE_LEN_BASE_M"],
                            handle_impulse_slope=float(c.get("HANDLE_LEN_IMPULSE_SLOPE", 0.066)),
                            force_form_factor=c["FORCE_FORM_FACTOR"],
                            algo=c,
                        )
                    )
                else:
                    per_s_v.append(_simulate_variant(s["aligned"], s["aeff"], name=v_name, algo=c, **v_kwargs))
        else:
            per_s_v = [
                _simulate_variant(s["aligned"], s["aeff"], name=v_name, algo=c, **v_kwargs)
                for s in valid_sessions
            ]
        if idx_v == 0:
            per_session_current_mc = per_s_v
        agg_variants.append(_aggregate_variant_results(v_name, per_s_v, weights))

    agg_variants.append(opt_result["variant"])
    if opt_result.get("ab_hr_variant") is not None:
        agg_variants.append(opt_result["ab_hr_variant"])
    if opt_result.get("ab_impulse_variant") is not None:
        agg_variants.append(opt_result["ab_impulse_variant"])

    per_session_summary: List[Dict[str, Any]] = []
    for idx_s, s in enumerate(valid_sessions):
        raw_v = raw_baselines[idx_s]
        mc_v = per_session_current_mc[idx_s]
        opt_v = opt_result["per_session_variants"][idx_s]
        hr_d = s["sim"].get("hr_diagnostics") or {}
        per_session_summary.append(
            {
                "start_utc": s["start_utc"],
                "sr_file": s["sr_path"].name,
                "gm_file": s["gm_path"].name,
                "active_s": s["active_s"],
                "applied_lag_s": s["applied_lag_s"],
                "hr_present": bool(hr_d.get("present", False)),
                "hr_mean_bpm": hr_d.get("mean_bpm", float("nan")) if hr_d.get("present") else float("nan"),
                "raw_loss": raw_v["loss"]["total_loss"],
                "current_mc_loss": mc_v["loss"]["total_loss"],
                "global_opt_loss": opt_v["loss"]["total_loss"],
                "raw_power_mae_w": raw_v["metrics"].get("power_w", {}).get("mae", float("nan")),
                "global_opt_power_mae_w": opt_v["metrics"].get("power_w", {}).get("mae", float("nan")),
                "raw_dist_err_m": raw_v.get("final_dist_err_m", float("nan")),
                "global_opt_dist_err_m": opt_v.get("final_dist_err_m", float("nan")),
            }
        )

    return {
        "status": "ok",
        "session_count": len(valid_sessions),
        "total_active_s": int(sum(s["active_s"] for s in valid_sessions)),
        "weighting": "active_duration_s",
        "hr_profile": eff_hr_profile,
        "hr_sessions_count": sum(1 for row in per_session_summary if row["hr_present"]),
        "per_session_summary": per_session_summary,
        "raw_garmin_baseline": agg_raw_baseline,
        "calibration": {
            "converged": opt_result["converged"],
            "optimizer_loss": opt_result["optimizer_loss"],
            "raw_garmin_loss": agg_raw_baseline["loss"]["total_loss"],
            "current_mc_loss": agg_variants[0]["loss"]["total_loss"],
            "current_constants": {k: c[k] for k in opt_result["recommended_constants"] if k in c},
            "recommended_constants": opt_result["recommended_constants"],
        },
        "variants": agg_variants,
    }


def print_global_report(
    global_sim: Dict[str, Any],
    estimator_meta: Optional[Dict[str, Any]] = None,
    applied_changes: Optional[Dict[str, Tuple[float, float]]] = None,
) -> None:
    print("\n" + "=" * 94)
    print(
        f"SYNTHÈSE GLOBALE CONSOLIDÉE — {global_sim.get('session_count', 0)} SÉANCE(S) "
        f"({global_sim.get('total_active_s', 0)}s actives, pondération par durée active)"
    )
    print("=" * 94)

    if global_sim.get("status") != "ok":
        print(f"  [!] Agrégation globale indisponible : {global_sim.get('reason')}")
        return

    print("\n[G1] RÉCAPITULATIF PAR SÉANCE (TRIÉ CHRONOLOGIQUEMENT, PARAMÈTRES GLOBAUX APPLIQUÉS)")
    hdr = (
        f"  {'Début (UTC)':<19} {'Référence':<26} {'Actif':>6} {'Lag':>5} {'FCmoy':>6} "
        f"{'LossBrut':>8} {'Loss.mc':>8} {'LossOpt':>8} {'P.MAE':>7} {'DistErr':>9}"
    )
    print(hdr)
    print("  " + "-" * (len(hdr) - 2))
    for row in global_sim.get("per_session_summary", []):
        dt_lbl = row["start_utc"][:19].replace("T", " ")
        d_err = row.get("global_opt_dist_err_m", float("nan"))
        d_str = f"{d_err:>+8.1f}m" if np.isfinite(d_err) else f"{'N/A':>9}"
        hr_m = row.get("hr_mean_bpm", float("nan"))
        hr_str = f"{hr_m:>6.1f}" if (row.get("hr_present") and np.isfinite(hr_m)) else f"{'N/A':>6}"
        print(
            f"  {dt_lbl:<19} {row['sr_file']:<26} {row['active_s']:>5}s {row['applied_lag_s']:>+4d}s {hr_str} "
            f"{_fmt(row['raw_loss'], 3):>8} {_fmt(row['current_mc_loss'], 3):>8} "
            f"{_fmt(row['global_opt_loss'], 3):>8} {_fmt(row['global_opt_power_mae_w'], 1):>7} {d_str}"
        )
    hp_g = global_sim.get("hr_profile")
    if hp_g:
        print(
            f"  Profil Cardio global : FC repos={hp_g['hr_rest_bpm']:.0f} bpm ({hp_g['hr_rest_source']}) | "
            f"FC max={hp_g['hr_max_bpm']:.0f} bpm ({hp_g['hr_max_source']}) | "
            f"Séances avec FC : {global_sim.get('hr_sessions_count', 0)}/{global_sim.get('session_count', 0)}"
        )

    print("\n[G2] SIMULATION AVANT / APRÈS GLOBALE DES VARIANTES FTMS (TOUTES SÉANCES RÉUNIES)")
    sh = f"  {'Variante':<56} {'P.Biais':>8} {'P.MAE':>7} {'P.RMSE':>7} {'All.MAE':>8} {'DistErr':>9} {'Loss':>7}"
    print(sh)
    print("  " + "-" * (len(sh) - 2))
    rows_to_print = [global_sim["raw_garmin_baseline"], *global_sim["variants"]]
    for v in rows_to_print:
        m = v["metrics"]
        p_bias = m.get("power_w", {}).get("bias", float("nan"))
        p_bias_str = f"{p_bias:>+8.1f}" if np.isfinite(p_bias) else f"{'N/A':>8}"
        d_err = v.get("final_dist_err_m", float("nan"))
        d_err_str = f"{d_err:>+8.1f}m" if np.isfinite(d_err) else f"{'N/A':>9}"
        loss_val = v.get("loss", {}).get("total_loss", float("nan"))
        print(
            f"  {v['name']:<56} "
            f"{p_bias_str} {_fmt(m.get('power_w', {}).get('mae'), 1):>7} {_fmt(m.get('power_w', {}).get('rmse'), 1):>7} "
            f"{_fmt(m.get('pace_s', {}).get('mae'), 2):>8} {d_err_str} {_fmt(loss_val, 3):>7}"
        )

    cal = global_sim.get("calibration")
    imp_variants = [v for v in global_sim.get("variants", []) if v["name"].startswith("8. Candidat A/B Impulse absolu")]
    if imp_variants and imp_variants[0].get("params"):
        ip = imp_variants[0]["params"]
        print("\n  Constantes optimales A/B Impulse absolu (hors --apply) :")
        print(
            f"    Séances avec wrist_drive_impulse : {ip.get('AB_IMPULSE_SESSIONS_WITH_IMPULSE')}/{ip.get('AB_IMPULSE_TOTAL_SESSIONS')} | "
            f"POWER_CAL={ip.get('POWER_CALIBRATION_FACTOR'):.3f} | V_REF={ip.get('CAL_REF_BOAT_SPEED_MS'):.3f} | "
            f"SPM_EXP={ip.get('CAL_SPM_EXP'):.3f} | REF_IMP={ip.get('CAL_REF_IMPULSE_MS'):.2f} m/s | "
            f"IMP_EXP={ip.get('CAL_IMPULSE_EXP'):.3f} | LEN_BASE={ip.get('HANDLE_LEN_BASE_M'):.2f} m | "
            f"LEN_IMP_SLOPE={ip.get('HANDLE_LEN_IMPULSE_SLOPE'):.3f}"
        )
    if cal:
        print("\n[G3] RECALIBRATION FTMS GLOBALE RECOMMANDÉE POUR WristRowerEstimator.mc (rowerrace.com)")
        if estimator_meta is not None:
            print(f"  Fichier cible   : {estimator_meta['path']}")
        print(
            f"  Coût global     : brut garmin.fit = {_fmt(cal.get('raw_garmin_loss'), 3)} | "
            f".mc actuel = {_fmt(cal.get('current_mc_loss'), 3)} -> optimisé global = {_fmt(cal.get('optimizer_loss'), 3)}"
        )
        print(f"  {'Constante':<28} {'Actuel (.mc)':>14} {'Recalibré':>14} {'Écart':>12}")
        print("  " + "-" * 72)
        curr_c = cal.get("current_constants", {})
        rec_c = cal.get("recommended_constants", {})
        for k, new_v in rec_c.items():
            old_v = curr_c.get(k)
            dec = 4 if k == "AEFF_SESSION_BASE_ALPHA" else (2 if k == "HANDLE_LEN_BASE_M" else 3)
            old_str = f"{old_v:.{dec}f}" if old_v is not None else "N/A"
            diff_str = f"{(new_v - old_v):+.{dec}f}" if old_v is not None else "N/A"
            print(f"  {k:<28} {old_str:>14} {new_v:>14.{dec}f} {diff_str:>12}")

        print("\n  Bloc Monkey C prêt à appliquer (garmin/source/WristRowerEstimator.mc) :")
        for k, new_v in rec_c.items():
            vis = "public" if k in ("POWER_CALIBRATION_FACTOR", "FORCE_FORM_FACTOR") else "private"
            dec = 4 if k == "AEFF_SESSION_BASE_ALPHA" else (2 if k == "HANDLE_LEN_BASE_M" else 3)
            print(f"    {vis} static const {k:<25} = {new_v:.{dec}f}f;")

        if applied_changes is not None:
            print(f"\n  [OK] --apply activé : {len(applied_changes)} constante(s) globale(s) mise(s) à jour dans WristRowerEstimator.mc.")
        else:
            print("\n  [i] Exécutez avec --apply pour écrire automatiquement ces constantes globales dans WristRowerEstimator.mc.")


def _resolve_default_path(candidates: List[str]) -> Path:
    for cand in candidates:
        p = Path(cand)
        if p.exists():
            return p
    return Path(candidates[0])


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description=(
            "Recalibration de l'estimation FTMS Garmin autonome (garmin.fit/.csv) "
            "sur la référence SmartRow (smartRow.fit/.csv) pour rowerrace.com."
        )
    )
    parser.add_argument(
        "--data-dir",
        type=Path,
        default=None,
        help="Répertoire à scanner en mode multi-couples (smartRow*/WaterRower* + garmin*). Défaut : data/ si aucun fichier explicite n'est passé.",
    )
    parser.add_argument(
        "--pair-tolerance-min",
        type=float,
        default=15.0,
        help="Tolérance maximale (minutes) sur l'écart de démarrage pour apparier un couple référence/Garmin (défaut : 15.0).",
    )
    parser.add_argument(
        "--shadow-fit",
        type=Path,
        default=None,
        help="Fichier .fit unique enregistré en mode Shadow (SmartRow BLE + trace capteurs wrist_* IDs 26..31, lag=0s).",
    )
    parser.add_argument(
        "--smartrow",
        type=Path,
        default=None,
        help="Chemin de la référence SmartRow (.fit ou .csv) en mode mono-couple.",
    )
    parser.add_argument(
        "--garmin",
        type=Path,
        default=None,
        help="Chemin des données montre Garmin autonome (.fit ou .csv) en mode mono-couple.",
    )
    parser.add_argument(
        "--estimator-mc",
        type=Path,
        default=DEFAULT_ESTIMATOR_MC,
        help="Chemin vers WristRowerEstimator.mc pour lire (et mettre à jour avec --apply) les constantes actuelles.",
    )
    parser.add_argument(
        "--align-mode",
        choices=("auto", "utc", "relative"),
        default="auto",
        help="Mode d'alignement temporel : 'utc' (horodatage absolu), 'relative' (t=0 au début), 'auto' (UTC puis repli relatif).",
    )
    parser.add_argument("--max-lag", type=int, default=30, help="Décalage maximal (s) testé par corrélation croisée")
    parser.add_argument(
        "--min-corr-for-lag",
        type=float,
        default=0.30,
        help="Corrélation minimale r requise pour appliquer le décalage optimal détecté (défaut : 0.30).",
    )
    parser.add_argument("--no-lag-shift", action="store_true", help="Ne pas appliquer le décalage optimal détecté")
    parser.add_argument(
        "--hr-rest",
        type=float,
        default=None,
        help="Override FC au repos (bpm) pour le modèle candidat cardio (sinon lu depuis user_profile du .fit, défaut 60 bpm).",
    )
    parser.add_argument(
        "--hr-max",
        type=float,
        default=None,
        help="Override FC maximale (bpm) pour le modèle candidat cardio (défaut : max(190, max observé)).",
    )
    parser.add_argument(
        "--apply",
        action="store_true",
        help="Appliquer automatiquement les constantes FTMS recalibrées dans WristRowerEstimator.mc.",
    )
    parser.add_argument("--json-out", type=Path, default=None, help="Exporter tous les résultats chiffrés en JSON")
    args = parser.parse_args(argv)

    algo, estimator_meta = load_estimator_constants(args.estimator_mc)
    use_multi_mode = (
        args.shadow_fit is None
        and args.smartrow is None
        and args.garmin is None
    ) or (args.data_dir is not None)

    if use_multi_mode:
        scan_dir = args.data_dir if args.data_dir is not None else Path("data")
        discovery = discover_session_pairs(scan_dir, tolerance_min=args.pair_tolerance_min)
        print_discovery_summary(discovery)
        if not discovery["pairs"]:
            raise RuntimeError(f"Aucun couple (smartRow*/WaterRower*, garmin*) apparié dans {scan_dir}.")

        session_results: List[Dict[str, Any]] = []
        total_pairs = len(discovery["pairs"])
        for idx, pair in enumerate(discovery["pairs"], start=1):
            sr_df = pair["sr_df"]
            sr_meta = pair["sr_meta"]
            gm_df = pair["gm_df"]
            gm_meta = pair["gm_meta"]
            gm_path = pair["gm_path"]

            sync_info = estimate_optimal_lag(
                sr_df,
                gm_df,
                max_lag_s=args.max_lag,
                align_mode=args.align_mode,
                min_corr_for_lag=args.min_corr_for_lag,
            )
            applied_lag = 0 if args.no_lag_shift else sync_info["recommended_lag_s"]
            aligned = align_series(sr_df, gm_df, lag_s=applied_lag, align_mode=sync_info["align_mode_used"])

            replay_25hz_s: Optional[Dict[str, Any]] = None
            if gm_path.suffix.lower() == ".fit":
                accel_df = load_fit_accelerometer_25hz(gm_path)
                if accel_df is not None:
                    replay_25hz_s = replay_wrist_estimator_25hz(accel_df, algo=algo, mode="legacy")
                    replay_25hz_s["horizontal_signed"] = replay_wrist_estimator_25hz(
                        accel_df, algo=algo, mode="horizontal_signed"
                    )

            metrics_s = compute_all_metrics(aligned)
            hr_profile_s = resolve_hr_profile(
                [gm_meta],
                [aligned],
                hr_rest_override=args.hr_rest,
                hr_max_override=args.hr_max,
            )
            sim_s = simulate_wrist_improvements(aligned, algo=algo, hr_profile=hr_profile_s)

            start_lbl = pair["start_utc"][:19].replace("T", " ")
            print(f"\n{'#' * 94}")
            print(f"SÉANCE {idx}/{total_pairs} — {start_lbl} UTC ({pair['sr_path'].name} <-> {gm_path.name})")
            print(f"{'#' * 94}")
            print_report(
                sr_meta,
                gm_meta,
                sync_info,
                applied_lag,
                metrics_s,
                sim_s,
                estimator_meta=estimator_meta,
                applied_changes=None,
                replay_25hz=replay_25hz_s,
                show_apply_hint=False,
            )

            session_results.append(
                {
                    "index": idx,
                    "start_utc": pair["start_utc"],
                    "start_diff_s": pair["start_diff_s"],
                    "overlap_s": pair["overlap_s"],
                    "sr_path": pair["sr_path"],
                    "gm_path": gm_path,
                    "sr_meta": sr_meta,
                    "gm_meta": gm_meta,
                    "sync_info": sync_info,
                    "applied_lag_s": applied_lag,
                    "aligned": aligned,
                    "metrics": metrics_s,
                    "sim": sim_s,
                    "replay_25hz": replay_25hz_s,
                }
            )

        global_hr_profile = resolve_hr_profile(
            [s["gm_meta"] for s in session_results],
            [s["aligned"] for s in session_results],
            hr_rest_override=args.hr_rest,
            hr_max_override=args.hr_max,
        )
        global_sim = simulate_wrist_improvements_multi(session_results, algo=algo, hr_profile=global_hr_profile)
        applied_changes_multi: Optional[Dict[str, Tuple[float, float]]] = None
        if args.apply:
            if global_sim.get("status") != "ok" or not global_sim.get("calibration"):
                raise RuntimeError("Impossible d'appliquer --apply : la recalibration FTMS globale n'a pas pu être calculée.")
            applied_changes_multi = apply_calibration_to_mc(
                args.estimator_mc,
                global_sim["calibration"]["recommended_constants"],
            )

        print_global_report(
            global_sim,
            estimator_meta=estimator_meta,
            applied_changes=applied_changes_multi,
        )

        if args.json_out is not None:
            payload = {
                "mode": "multi_pair",
                "estimator_meta": estimator_meta,
                "discovery": {
                    "data_dir": discovery["data_dir"],
                    "tolerance_min": discovery["tolerance_min"],
                    "pair_count": len(discovery["pairs"]),
                    "unmatched_reference": discovery["unmatched_reference"],
                    "unmatched_garmin": discovery["unmatched_garmin"],
                    "ignored_files": discovery["ignored_files"],
                },
                "sessions": [
                    {
                        "index": s["index"],
                        "start_utc": s["start_utc"],
                        "start_diff_s": s["start_diff_s"],
                        "overlap_s": s["overlap_s"],
                        "smartrow_meta": s["sr_meta"],
                        "garmin_meta": s["gm_meta"],
                        "sync_info": s["sync_info"],
                        "applied_lag_s": s["applied_lag_s"],
                        "metrics": s["metrics"],
                        "simulations": s["sim"],
                        "replay_25hz": s["replay_25hz"],
                    }
                    for s in session_results
                ],
                "global_simulation": global_sim,
                "applied_changes": (
                    {k: {"old": v[0], "new": v[1]} for k, v in applied_changes_multi.items()}
                    if applied_changes_multi is not None
                    else None
                ),
            }
            args.json_out.parent.mkdir(parents=True, exist_ok=True)
            args.json_out.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
            print(f"\nRésultats JSON exportés vers : {args.json_out}")

        return 0

    replay_25hz: Optional[Dict[str, Any]] = None

    if args.shadow_fit is not None:
        sr_df, sr_meta, gm_df, gm_meta = load_shadow_fit(args.shadow_fit, algo=algo)
        sync_info = {
            "align_mode_requested": "shadow",
            "align_mode_used": "shadow",
            "utc_overlap_s": sr_meta["duration_s"],
            "relative_shift_s": 0.0,
            "start_offset_gm_minus_sr_s": 0.0,
            "metric_used": "wrist_spm",
            "raw_overlap_start": sr_meta["start_utc"],
            "raw_overlap_end": sr_meta["end_utc"],
            "raw_overlap_s": sr_meta["duration_s"],
            "r_at_lag0_full": float("nan"),
            "r_at_lag0_steady": float("nan"),
            "best_lag_s": 0,
            "recommended_lag_s": 0,
            "min_corr_for_lag": float(args.min_corr_for_lag),
            "lag_rejected_low_corr": False,
            "r_at_best_lag_steady": float("nan"),
            "r_at_best_lag_full": float("nan"),
        }
        applied_lag = 0
        aligned = align_series(sr_df, gm_df, lag_s=0, align_mode="utc")
        accel_df = load_fit_accelerometer_25hz(args.shadow_fit)
        if accel_df is not None:
            replay_25hz = replay_wrist_estimator_25hz(accel_df, algo=algo, mode="legacy")
            replay_25hz["horizontal_signed"] = replay_wrist_estimator_25hz(
                accel_df, algo=algo, mode="horizontal_signed"
            )
    else:
        sr_path = args.smartrow if args.smartrow is not None else _resolve_default_path(
            ["data/smartRow.fit", "data/smartrow.fit", "data/smartrow.csv"]
        )
        gm_path = args.garmin if args.garmin is not None else _resolve_default_path(
            ["data/garmin.fit", "data/garmin.csv"]
        )
        sr_df, sr_meta = load_smartrow(sr_path)
        gm_df, gm_meta = load_garmin(gm_path)

        sync_info = estimate_optimal_lag(
            sr_df,
            gm_df,
            max_lag_s=args.max_lag,
            align_mode=args.align_mode,
            min_corr_for_lag=args.min_corr_for_lag,
        )
        applied_lag = 0 if args.no_lag_shift else sync_info["recommended_lag_s"]
        aligned = align_series(sr_df, gm_df, lag_s=applied_lag, align_mode=sync_info["align_mode_used"])
        if gm_path.suffix.lower() == ".fit":
            accel_df = load_fit_accelerometer_25hz(gm_path)
            if accel_df is not None:
                replay_25hz = replay_wrist_estimator_25hz(accel_df, algo=algo, mode="legacy")
                replay_25hz["horizontal_signed"] = replay_wrist_estimator_25hz(
                    accel_df, algo=algo, mode="horizontal_signed"
                )

    metrics = compute_all_metrics(aligned)
    single_hr_profile = resolve_hr_profile(
        [gm_meta],
        [aligned],
        hr_rest_override=args.hr_rest,
        hr_max_override=args.hr_max,
    )
    sim = simulate_wrist_improvements(aligned, algo=algo, hr_profile=single_hr_profile)

    applied_changes: Optional[Dict[str, Tuple[float, float]]] = None
    if args.apply:
        if sim.get("status") != "ok" or not sim.get("calibration"):
            raise RuntimeError("Impossible d'appliquer --apply : la recalibration FTMS n'a pas pu être calculée.")
        applied_changes = apply_calibration_to_mc(
            args.estimator_mc,
            sim["calibration"]["recommended_constants"],
        )

    print_report(
        sr_meta,
        gm_meta,
        sync_info,
        applied_lag,
        metrics,
        sim,
        estimator_meta=estimator_meta,
        applied_changes=applied_changes,
        replay_25hz=replay_25hz,
    )

    if args.json_out is not None:
        payload = {
            "estimator_meta": estimator_meta,
            "smartrow_meta": sr_meta,
            "garmin_meta": gm_meta,
            "sync_info": sync_info,
            "applied_lag_s": applied_lag,
            "metrics": metrics,
            "simulations": sim,
            "replay_25hz": replay_25hz,
            "applied_changes": (
                {k: {"old": v[0], "new": v[1]} for k, v in applied_changes.items()}
                if applied_changes is not None
                else None
            ),
        }
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"\nRésultats JSON exportés vers : {args.json_out}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
