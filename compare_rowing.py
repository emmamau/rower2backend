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
    "MIN_HANDLE_LENGTH_M": 0.85,
    "MAX_HANDLE_LENGTH_M": 1.25,
    "FORCE_FORM_FACTOR": 0.618,
    "FORCE_CALIBRATION_GAIN": 1.00,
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
        "AEFF_SESSION_BASE_ALPHA": 4,
        "HANDLE_LEN_BASE_M": 2,
        "HANDLE_LEN_SLOPE": 3,
        "FORCE_FORM_FACTOR": 3,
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
    }

    present_cols: Dict[str, str] = {}
    for canon, cands in mapping.items():
        col = _find_col(raw, cands)
        if col is not None:
            vals = _to_numeric(raw[col])
            if canon == "stroke_length_cm" and vals.dropna().gt(0).any() and vals[vals > 0].median() < 3.0:
                vals = vals * 100.0
            out[canon] = vals
            present_cols[canon] = col

    out = out.dropna(subset=["timestamp"]).sort_values("timestamp").reset_index(drop=True)
    out = out.drop_duplicates(subset=["timestamp"], keep="last").reset_index(drop=True)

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
        "raw_total_distance_m": float(out["distance_m"].iloc[-1]) if "distance_m" in out else None,
        "raw_total_strokes": float(out["stroke_count"].iloc[-1]) if "stroke_count" in out else None,
        "fit_session": session_summary or None,
    }
    return out, meta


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
# Étape 4 : Reconstruction de a_eff et simulation Avant / Après
# =============================================================================
def reconstruct_aeff(aligned: pd.DataFrame) -> np.ndarray:
    """
    Reconstruit la trajectoire de _smoothedAEff(t) en inversant l'équation
    de WristRowerEstimator.estimateDynamicPowerFromIntensity :
        P = 2.80 * 0.655 * (3.93 * (spm/24)^0.45 * (aEff/5.60)^0.22)^3
    """
    spm = np.clip(aligned["gm_spm"].to_numpy(dtype=float), CURRENT_ALGO["MIN_SPM"], CURRENT_ALGO["MAX_SPM"])
    power = np.clip(aligned["gm_power_w"].to_numpy(dtype=float), 1.0, CURRENT_ALGO["MAX_WATTS"])

    c = CURRENT_ALGO
    base_p = (
        c["ERG_DRAG_CONST"]
        * c["POWER_CALIBRATION_FACTOR"]
        * (c["CAL_REF_BOAT_SPEED_MS"] ** 3)
        * ((spm / c["CAL_REF_SPM"]) ** (3.0 * c["CAL_SPM_EXP"]))
    )
    ratio = np.clip(power / np.maximum(base_p, 1e-6), 0.05, 20.0)
    aeff = c["CAL_REF_ACCEL_MS2"] * (ratio ** (1.0 / (3.0 * c["CAL_ACCEL_EXP"])))
    return np.clip(aeff, 1.50, 18.00)


def _simulate_variant(
    aligned: pd.DataFrame,
    aeff: np.ndarray,
    *,
    name: str,
    power_cal_factor: float,
    ref_boat_speed: float,
    spm_exp: float,
    accel_exp: float,
    aeff_norm_mode: str = "raw",  # "raw" | "clamp" | "adaptive_ema"
    aeff_clamp: Tuple[float, float] = (4.0, 7.0),
    aeff_base_alpha: float = 0.008,  # EMA lente (~125 s) pour annuler la dérive d'angle de poignet
    handle_base_m: float = 1.13,
    handle_slope: float = 0.025,
    handle_spm_slope: float = 0.0,  # optionnel: longueur légèrement inverse à la cadence
    force_form_factor: float = 0.61,
    force_gain: float = 1.00,
) -> Dict[str, Any]:
    """
    Simule en Python une variante embarquée de WristRowerEstimator.mc + RowerDataModel.mc
    sur les entrées Garmin (spm et aEff reconstruit) et compare à SmartRow.
    """
    spm = np.clip(aligned["gm_spm"].to_numpy(dtype=float), 10.0, 36.0)
    n = len(spm)

    if aeff_norm_mode == "clamp":
        aeff_eff = np.clip(aeff, aeff_clamp[0], aeff_clamp[1])
        aeff_ratio = aeff_eff / CURRENT_ALGO["CAL_REF_ACCEL_MS2"]
    elif aeff_norm_mode == "adaptive_ema":
        # Normalisation en ligne O(1) : suit la baseline lente du poignet pour éliminer
        # les sauts d'angle / dérives longues tout en conservant les variations rapides d'effort.
        base = np.empty(n, dtype=float)
        b = float(aeff[0])
        for i in range(n):
            b = (1.0 - aeff_base_alpha) * b + aeff_base_alpha * float(aeff[i])
            base[i] = max(b, 2.0)
        aeff_ratio = np.clip(aeff / base, 0.80, 1.25)
        aeff_eff = CURRENT_ALGO["CAL_REF_ACCEL_MS2"] * aeff_ratio
    else:
        aeff_eff = aeff
        aeff_ratio = aeff_eff / CURRENT_ALGO["CAL_REF_ACCEL_MS2"]

    v_boat = (
        ref_boat_speed
        * ((spm / CURRENT_ALGO["CAL_REF_SPM"]) ** spm_exp)
        * (aeff_ratio ** accel_exp)
    )
    watts = np.clip(CURRENT_ALGO["ERG_DRAG_CONST"] * (v_boat ** 3) * power_cal_factor, 0.0, 250.0)
    watts_int = np.floor(watts + 0.5)

    # Allure (/500m) identique à RowerDataModel.updateFromWristEstimation
    pace_s = np.where(
        watts_int > 0,
        np.floor(500.0 * ((2.80 / np.maximum(watts_int, 1.0)) ** (1.0 / 3.0)) + 0.5),
        np.nan,
    )

    # Distance intégrée à 1 Hz identique à RowerDataModel.onOneSecondTick
    c2_speed = np.where(watts_int > 0, (watts_int / 2.80) ** (1.0 / 3.0), 0.0)
    c2_speed = np.minimum(c2_speed, 8.33)
    dist_tared = np.cumsum(c2_speed) - c2_speed[0]

    # Longueur de tirage (cm)
    len_m = (
        handle_base_m
        + (aeff_eff - CURRENT_ALGO["HANDLE_LEN_REF_AEFF"]) * handle_slope
        + (spm - CURRENT_ALGO["CAL_REF_SPM"]) * handle_spm_slope
    )
    len_m = np.clip(len_m, CURRENT_ALGO["MIN_HANDLE_LENGTH_M"], CURRENT_ALGO["MAX_HANDLE_LENGTH_M"])
    len_cm = np.floor(len_m * 100.0 + 0.5)

    # Travail par coup (J) et Force max (N)
    work_j = (watts_int * 60.0) / spm
    peak_force_n = np.floor((work_j / (len_m * force_form_factor)) * force_gain + 0.5)

    # Évaluation face à SmartRow (uniquement pour les colonnes présentes)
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
    return {
        "name": name,
        "metrics": metrics,
        "final_dist_sr_m": final_dist_sr,
        "final_dist_sim_m": final_dist_sim,
        "final_dist_err_m": final_dist_sim - final_dist_sr,
        "final_dist_err_pct": (final_dist_sim - final_dist_sr) / final_dist_sr * 100.0 if final_dist_sr > 0 else float("nan"),
    }


def simulate_wrist_improvements(aligned: pd.DataFrame) -> Dict[str, Any]:
    """Exécute la batterie de simulations Avant / Après sur les données alignées."""
    required = {"gm_spm", "gm_power_w", "sr_power_w", "sr_pace_s", "sr_distance_m_tared"}
    if not required.issubset(aligned.columns):
        return {"status": "skipped", "reason": "Colonnes insuffisantes pour la simulation."}

    aeff = reconstruct_aeff(aligned)

    # Diagnostic de la corrélation entre aEff et la vraie puissance SmartRow
    mask = (
        np.isfinite(aligned["sr_power_w"])
        & (aligned["sr_power_w"] > 0)
        & np.isfinite(aligned["gm_power_w"])
        & (aligned["gm_power_w"] > 0)
        & np.isfinite(aligned["gm_spm"])
        & (aligned["gm_spm"] > 0)
    )
    if int(mask.sum()) < 5:
        return {"status": "skipped", "reason": "Points valides insuffisants pour la simulation."}

    def _safe_r(x: np.ndarray, y: np.ndarray) -> float:
        if len(x) < 3 or np.std(x) < 1e-9 or np.std(y) < 1e-9:
            return float("nan")
        return float(pearsonr(x, y)[0])

    r_aeff_sr_power = _safe_r(aeff[mask], aligned["sr_power_w"].to_numpy()[mask])
    r_aeff_gm_power = _safe_r(aeff[mask], aligned["gm_power_w"].to_numpy()[mask])
    r_spm_sr_power = _safe_r(aligned["gm_spm"].to_numpy()[mask], aligned["sr_power_w"].to_numpy()[mask])

    # Facteur de calibration empirique optimal sur cette séance (à paramètres actuels)
    sr_p_mean = float(aligned["sr_power_w"][mask].mean())
    gm_p_mean = float(aligned["gm_power_w"][mask].mean())
    scale_only = CURRENT_ALGO["POWER_CALIBRATION_FACTOR"] * (sr_p_mean / gm_p_mean)

    # Facteur de calibration optimal lorsque aEff est neutralisé (aEff_ratio ~ 1)
    spm_arr = np.clip(aligned["gm_spm"].to_numpy()[mask], 10.0, 36.0)
    raw_spm_model = CURRENT_ALGO["ERG_DRAG_CONST"] * (
        (CURRENT_ALGO["CAL_REF_BOAT_SPEED_MS"] * ((spm_arr / 24.0) ** 0.45)) ** 3
    )
    opt_cal_spm_only = float(np.sum(raw_spm_model * aligned["sr_power_w"].to_numpy()[mask]) / np.sum(raw_spm_model ** 2))

    # Estimation exposant SPM optimal en log-log sur SmartRow (P ~ SPM^k => CAL_SPM_EXP = k/3)
    sr_spm_arr = aligned["sr_spm"].to_numpy()[mask] if "sr_spm" in aligned else spm_arr
    sr_pow_arr = aligned["sr_power_w"].to_numpy()[mask]
    spm_valid = np.isfinite(sr_spm_arr) & (sr_spm_arr > 0)
    if int(spm_valid.sum()) >= 3 and np.std(sr_spm_arr[spm_valid]) > 1e-9:
        log_slope_sr, _ = np.polyfit(np.log(sr_spm_arr[spm_valid] / 24.0), np.log(sr_pow_arr[spm_valid]), 1)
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

    eff_handle_base_m = round(sr_len_mean_m, 2) if sr_len_mean_m is not None else CURRENT_ALGO["HANDLE_LEN_BASE_M"]
    eff_form_factor = round(sr_q_mean, 3) if sr_q_mean is not None else CURRENT_ALGO["FORCE_FORM_FACTOR"]

    variants = [
        _simulate_variant(
            aligned, aeff,
            name="0. Actuel (WristRowerEstimator.mc)",
            power_cal_factor=0.655,
            ref_boat_speed=3.93,
            spm_exp=0.45,
            accel_exp=0.22,
            aeff_norm_mode="raw",
            handle_base_m=1.13,
            handle_slope=0.025,
            force_form_factor=0.61,
        ),
        _simulate_variant(
            aligned, aeff,
            name=f"1. Recalibration gain seul (POWER_CAL={scale_only:.3f})",
            power_cal_factor=round(scale_only, 3),
            ref_boat_speed=3.93,
            spm_exp=0.45,
            accel_exp=0.22,
            aeff_norm_mode="raw",
            handle_base_m=1.13,
            handle_slope=0.025,
            force_form_factor=0.61,
        ),
        _simulate_variant(
            aligned, aeff,
            name="2. Anti-dérive aEff (EMA adaptative + ACCEL_EXP=0.06)",
            power_cal_factor=round(opt_cal_spm_only, 3),
            ref_boat_speed=3.93,
            spm_exp=0.45,
            accel_exp=0.06,
            aeff_norm_mode="adaptive_ema",
            aeff_base_alpha=0.008,
            handle_base_m=1.13,
            handle_slope=0.025,
            force_form_factor=0.61,
        ),
        _simulate_variant(
            aligned, aeff,
            name=f"3. Ablation SPM pur (ACCEL_EXP=0.00, POWER_CAL={opt_cal_spm_only:.3f})",
            power_cal_factor=round(opt_cal_spm_only, 3),
            ref_boat_speed=3.93,
            spm_exp=0.45,
            accel_exp=0.00,
            aeff_norm_mode="raw",
            handle_base_m=1.06,
            handle_slope=0.000,
            force_form_factor=0.617,
        ),
        _simulate_variant(
            aligned, aeff,
            name="4. Combinaison complète (EMA aEff + ACCEL_EXP=0.06 + Bioméca)",
            power_cal_factor=round(opt_cal_spm_only, 3),
            ref_boat_speed=3.93,
            spm_exp=0.45,
            accel_exp=0.06,
            aeff_norm_mode="adaptive_ema",
            aeff_base_alpha=0.008,
            handle_base_m=eff_handle_base_m,
            handle_slope=0.008,
            force_form_factor=eff_form_factor,
        ),
    ]

    return {
        "status": "ok",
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
            "sr_log_power_vs_spm_slope": float(log_slope_sr),
            "sr_mean_length_m": sr_len_mean_m,
            "sr_mean_form_factor": sr_q_mean,
            "opt_cal_scale_only": float(scale_only),
            "opt_cal_spm_only": float(opt_cal_spm_only),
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
) -> None:
    print("=" * 88)
    print("ANALYSE COMPARATIVE : SMARTROW (VÉRITÉ TERRAIN) vs GARMIN (MODE AUTONOME)")
    print("=" * 88)

    print("\n[1] SOURCES DE DONNÉES")
    sr_dt_str = f", dt={sr_meta['median_dt_s']:.1f}s" if sr_meta.get("median_dt_s") is not None and np.isfinite(sr_meta["median_dt_s"]) else ""
    print(f"  SmartRow : {sr_meta['path']} ({sr_meta['format']}, {sr_meta['rows']} lignes{sr_dt_str}, {sr_meta['duration_s']:.0f}s)")
    print(f"             {sr_meta['start_utc']} -> {sr_meta['end_utc']} | Dist={sr_meta['raw_total_distance_m']} m | Coups={sr_meta['raw_total_strokes']}")
    derived_sr = [f"{k} ({v})" for k, v in sr_meta.get("columns_mapped", {}).items() if str(v).startswith("derived:")]
    if derived_sr:
        print(f"             Métriques dérivées : {', '.join(derived_sr)}")
    print(f"  Garmin   : {gm_meta['path']} ({gm_meta['format']}, {gm_meta['rows']} lignes, dt={gm_meta['median_dt_s']}s, {gm_meta['duration_s']:.0f}s)")
    print(f"             {gm_meta['start_utc']} -> {gm_meta['end_utc']} | Dist={gm_meta['raw_total_distance_m']} m | Coups={gm_meta['raw_total_strokes']}")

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
    best_r_val = sync_info.get("r_at_best_lag_steady")
    if best_r_val is None or not np.isfinite(best_r_val) or best_r_val < 0.25:
        print("  [!] Corrélation faible entre les deux séries : vérifiez qu'il s'agit bien de la même séance.")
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
        print("\n[7] DIAGNOSTIC DE L'ÉTAT INTERNE (_smoothedAEff RECONSTRUIT)")
        print(
            f"  aEff (m/s²) : moy={ae['mean']:.2f}, std={ae['std']:.2f}, "
            f"min={ae['min']:.2f}, p10={ae['p10']:.2f}, p50={ae['p50']:.2f}, p90={ae['p90']:.2f}, max={ae['max']:.2f}"
        )
        print(
            f"  Corrélations : r(aEff, Power_SR) = {ae['r_aeff_vs_sr_power']:+.3f} | "
            f"r(aEff, Power_GM) = {ae['r_aeff_vs_gm_power']:+.3f} | "
            f"r(SPM_GM, Power_SR) = {ae['r_spm_vs_sr_power']:+.3f}"
        )
        len_str = f"{ae['sr_mean_length_m']*100:.1f} cm" if ae.get("sr_mean_length_m") is not None else "N/A"
        ff_str = f"{ae['sr_mean_form_factor']:.3f}" if ae.get("sr_mean_form_factor") is not None else "N/A"
        print(
            f"  Paramètres empiriques SmartRow : pente log(P)/log(SPM) = {_fmt(ae['sr_log_power_vs_spm_slope'], 2)} | "
            f"Longueur moy = {len_str} | Facteur de forme = {ff_str}"
        )

        print("\n[8] SIMULATION AVANT / APRÈS DES AMÉLIORATIONS PROPOSÉES")
        sh = f"  {'Variante':<56} {'P.Biais':>8} {'P.MAE':>7} {'P.RMSE':>7} {'All.MAE':>8} {'DistErr':>9} {'F.MAE':>7} {'W.MAE':>7} {'L.MAE':>7}"
        print(sh)
        print("  " + "-" * (len(sh) - 2))
        for v in sim["variants"]:
            m = v["metrics"]
            p_bias = m["power_w"]["bias"]
            p_bias_str = f"{p_bias:>+8.1f}" if np.isfinite(p_bias) else f"{'N/A':>8}"
            print(
                f"  {v['name']:<56} "
                f"{p_bias_str} {_fmt(m.get('power_w', {}).get('mae'), 1):>7} {_fmt(m.get('power_w', {}).get('rmse'), 1):>7} "
                f"{_fmt(m.get('pace_s', {}).get('mae'), 2):>8} {v['final_dist_err_m']:>+8.1f}m "
                f"{_fmt(m.get('peak_force_n', {}).get('mae'), 1):>7} {_fmt(m.get('stroke_work_j', {}).get('mae'), 1):>7} {_fmt(m.get('stroke_length_cm', {}).get('mae'), 1):>7}"
            )


def _resolve_default_path(candidates: List[str]) -> Path:
    for cand in candidates:
        p = Path(cand)
        if p.exists():
            return p
    return Path(candidates[0])


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Analyse comparative SmartRow (.csv ou .fit) vs Garmin autonome (.csv ou .fit)."
    )
    parser.add_argument(
        "--smartrow",
        type=Path,
        default=None,
        help="Chemin de l'export SmartRow (.csv ou .fit). Défaut : auto dans data/ (smartrow.csv / smartRow.fit).",
    )
    parser.add_argument(
        "--garmin",
        type=Path,
        default=None,
        help="Chemin de l'export Garmin (.csv ou .fit). Défaut : auto dans data/ (garmin.csv / garmin.fit).",
    )
    parser.add_argument(
        "--align-mode",
        choices=("auto", "utc", "relative"),
        default="auto",
        help="Mode d'alignement temporel : 'utc' (horodatage absolu), 'relative' (t=0 au début), 'auto' (UTC puis repli relatif).",
    )
    parser.add_argument("--max-lag", type=int, default=30, help="Décalage maximal (s) testé par corrélation croisée")
    parser.add_argument("--no-lag-shift", action="store_true", help="Ne pas appliquer le décalage optimal détecté")
    parser.add_argument("--json-out", type=Path, default=None, help="Exporter tous les résultats chiffrés en JSON")
    args = parser.parse_args(argv)

    sr_path = args.smartrow if args.smartrow is not None else _resolve_default_path(
        ["data/smartrow.csv", "data/smartRow.fit", "data/smartrow.fit"]
    )
    gm_path = args.garmin if args.garmin is not None else _resolve_default_path(
        ["data/garmin.csv", "data/garmin.fit"]
    )

    sr_df, sr_meta = load_smartrow(sr_path)
    gm_df, gm_meta = load_garmin(gm_path)

    sync_info = estimate_optimal_lag(sr_df, gm_df, max_lag_s=args.max_lag, align_mode=args.align_mode)
    applied_lag = 0 if args.no_lag_shift else sync_info["best_lag_s"]
    aligned = align_series(sr_df, gm_df, lag_s=applied_lag, align_mode=sync_info["align_mode_used"])

    metrics = compute_all_metrics(aligned)
    sim = simulate_wrist_improvements(aligned)

    print_report(sr_meta, gm_meta, sync_info, applied_lag, metrics, sim)

    if args.json_out is not None:
        payload = {
            "smartrow_meta": sr_meta,
            "garmin_meta": gm_meta,
            "sync_info": sync_info,
            "applied_lag_s": applied_lag,
            "metrics": metrics,
            "simulations": sim,
        }
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"\nRésultats JSON exportés vers : {args.json_out}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
