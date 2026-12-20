"""End-to-end rowing sync, verify, calibrate, bump version & Garmin build pipeline.

Designed to be invoked from a Telegram bot (compact UTF-8 summary on stdout,
optional `--json` output, and non-zero exit code on failure).
"""

from __future__ import annotations

import argparse
import csv
import json
import re
import subprocess
import sys
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

# Support direct execution via `python tools/sync_and_release.py`
if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from tools.config import REPO_ROOT, SourceReport, load_settings
from tools.fetch_workouts import copy_items_to_dir
from tools.garmin_fetcher import fetch_garmin_workouts
from tools.garmin_store_deployer import deploy_garmin_store, login_garmin_store
from tools.smartrow_fetcher import fetch_smartrow_workouts


@dataclass
class SessionWindow:
    source: str
    path: Path
    start_utc: datetime
    end_utc: datetime
    duration_s: float


@dataclass
class MatchedPair:
    garmin: SessionWindow
    smartrow: SessionWindow
    start_diff_s: float
    overlap_s: float

    def to_dict(self) -> dict[str, object]:
        return {
            "garmin_path": str(self.garmin.path),
            "smartrow_path": str(self.smartrow.path),
            "garmin_start_utc": self.garmin.start_utc.isoformat(),
            "smartrow_start_utc": self.smartrow.start_utc.isoformat(),
            "start_diff_s": round(self.start_diff_s, 1),
            "overlap_s": round(self.overlap_s, 1),
        }


def _configure_stdout() -> None:
    if hasattr(sys.stdout, "reconfigure"):
        try:
            sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass


def _parse_iso_utc(raw: str) -> datetime | None:
    text = (raw or "").strip()
    if not text:
        return None
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(text)
    except ValueError:
        return None
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def read_garmin_window(path: Path) -> SessionWindow | None:
    """Read UTC start/end window from a Garmin `.fit` file."""
    import fitparse

    try:
        ff = fitparse.FitFile(str(path))
        for msg in ff.get_messages("session"):
            fields = {f.name: f.value for f in msg.fields}
            start = fields.get("start_time") or fields.get("timestamp")
            elapsed = fields.get("total_elapsed_time") or fields.get("total_timer_time") or 0
            if isinstance(start, datetime):
                start_utc = (
                    start.replace(tzinfo=timezone.utc)
                    if start.tzinfo is None
                    else start.astimezone(timezone.utc)
                )
                dur = float(elapsed or 0.0)
                end_utc = datetime.fromtimestamp(
                    start_utc.timestamp() + dur,
                    tz=timezone.utc,
                )
                return SessionWindow("garmin", path, start_utc, end_utc, dur)
    except Exception:
        return None
    return None


def read_smartrow_window(path: Path) -> SessionWindow | None:
    """Read UTC start/end window from a SmartRow `.csv` file."""
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
        lines = [ln for ln in text.splitlines() if ln.strip()]
        if len(lines) < 2:
            return None
        sep = ";" if lines[0].count(";") > lines[0].count(",") else ","
        reader = csv.reader(lines, delimiter=sep)
        header = [h.strip() for h in next(reader)]
        ts_idx = next(
            (i for i, h in enumerate(header) if "timestamp" in h.lower()),
            2 if len(header) > 2 else -1,
        )
        if ts_idx < 0:
            return None
        first_dt: datetime | None = None
        last_dt: datetime | None = None
        for row in reader:
            if ts_idx >= len(row):
                continue
            dt = _parse_iso_utc(row[ts_idx])
            if dt is None:
                continue
            if first_dt is None:
                first_dt = dt
            last_dt = dt
        if first_dt is None or last_dt is None:
            return None
        dur = max(0.0, (last_dt - first_dt).total_seconds())
        return SessionWindow("smartrow", path, first_dt, last_dt, dur)
    except Exception:
        return None


def find_latest_matching_pair(
    garmin_paths: list[Path],
    smartrow_paths: list[Path],
    tolerance_min: float = 15.0,
    min_overlap_s: float = 120.0,
) -> MatchedPair | None:
    """Return the most recent matching Garmin/SmartRow session pair."""
    g_windows = [w for p in garmin_paths if (w := read_garmin_window(p)) is not None]
    s_windows = [w for p in smartrow_paths if (w := read_smartrow_window(p)) is not None]

    candidates: list[MatchedPair] = []
    tol_s = tolerance_min * 60.0
    for gw in g_windows:
        for sw in s_windows:
            start_diff = abs((gw.start_utc - sw.start_utc).total_seconds())
            overlap_start = max(gw.start_utc, sw.start_utc)
            overlap_end = min(gw.end_utc, sw.end_utc)
            overlap_s = max(0.0, (overlap_end - overlap_start).total_seconds())
            if start_diff <= tol_s and overlap_s >= min_overlap_s:
                candidates.append(MatchedPair(gw, sw, start_diff, overlap_s))

    if not candidates:
        return None
    candidates.sort(key=lambda c: (c.smartrow.start_utc, -c.start_diff_s), reverse=True)
    return candidates[0]


def read_manifest_version(manifest_path: Path | None = None) -> str:
    path = manifest_path or (REPO_ROOT / "garmin" / "manifest.xml")
    text = path.read_text(encoding="utf-8")
    m = re.search(r'<iq:application\b[^>]*\bversion="([^"]+)"', text)
    if not m:
        raise ValueError(f"Version introuvable dans {path}")
    return m.group(1).strip()


def bump_patch_version(version: str) -> str:
    parts = version.strip().split(".")
    if len(parts) < 2 or not parts[-1].isdigit():
        raise ValueError(f"Format de version non supporté : {version!r}")
    parts[-1] = str(int(parts[-1]) + 1)
    return ".".join(parts)


def run_compare_apply(apply_changes: bool = True) -> dict[str, Any]:
    """Run `compare_rowing.py` (with optional `--apply`) and capture summary lines."""
    venv_py = REPO_ROOT / ".venv-analysis" / "Scripts" / "python.exe"
    python_exe = str(venv_py) if venv_py.exists() else sys.executable
    out_dir = REPO_ROOT / "resultat"
    out_dir.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
    txt_out = out_dir / f"resultat_{stamp}.txt"
    json_out = out_dir / f"resultat_{stamp}.json"

    cmd = [python_exe, str(REPO_ROOT / "compare_rowing.py"), "--json-out", str(json_out)]
    if apply_changes:
        cmd.append("--apply")

    proc = subprocess.run(
        cmd,
        cwd=str(REPO_ROOT),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=False,
    )
    combined = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")
    txt_out.write_text(combined, encoding="utf-8")

    highlights: list[str] = []
    for line in combined.splitlines():
        if any(
            marker in line
            for marker in (
                "Coût global",
                "0. Actuel",
                "5. Recalibration FTMS optimisée globale",
                "[OK] --apply",
                "SYNTHÈSE GLOBALE",
            )
        ):
            highlights.append(line.strip())

    return {
        "ok": proc.returncode == 0,
        "exit_code": proc.returncode,
        "applied": apply_changes and proc.returncode == 0,
        "report_txt": str(txt_out),
        "report_json": str(json_out),
        "highlights": highlights,
        "error": combined.strip()[-500:] if proc.returncode != 0 else None,
    }


def run_garmin_build(new_version: str, device: str = "") -> dict[str, Any]:
    """Run `garmin/build-store.ps1` with `-Version` (and optional `-Device`)."""
    script = REPO_ROOT / "garmin" / "build-store.ps1"
    cmd = [
        "powershell",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(script),
        "-Version",
        new_version,
    ]
    if device:
        cmd.extend(["-Device", device])

    proc = subprocess.run(
        cmd,
        cwd=str(REPO_ROOT),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=False,
    )
    combined = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")

    artifact: str | None = None
    m = re.search(r"\[build-store\] SUCCESS:\s*(.+)", combined)
    if m:
        raw_artifact = m.group(1).strip()
        artifact = re.sub(r"\s+\([^)]*\)\s*$", "", raw_artifact).strip()

    return {
        "ok": proc.returncode == 0,
        "exit_code": proc.returncode,
        "version": new_version,
        "device": device or "all",
        "artifact": artifact,
        "error": combined.strip()[-500:] if proc.returncode != 0 else None,
    }


def format_telegram_summary(result: dict[str, Any]) -> str:
    """Format a compact, readable summary suitable for Telegram."""
    status = "OK" if result["ok"] else "ERREUR"
    lines: list[str] = [f"=== Sync & Release Garmin ({status}) ==="]

    if result.get("error"):
        lines.append(f"Erreur : {result['error']}")

    for src in result.get("fetch", []):
        src_ok = "OK" if src["ok"] else "ERREUR"
        lines.append(f"\n[{src['source'].upper()}] {src_ok}")
        if src.get("error"):
            lines.append(f"  {src['error']}")
        for item in src.get("items", []):
            lines.append(
                f"  - {item['status']} | {item['date']} | {item['duration']}"
            )

    pair = result.get("pair")
    if pair:
        lines.append(
            f"\n[APPARIEMENT] OK (Δdébut={pair['start_diff_s']}s, chev.={pair['overlap_s']}s)\n"
            f"  GM: {Path(pair['garmin_path']).name}\n"
            f"  SR: {Path(pair['smartrow_path']).name}"
        )

    cmp_res = result.get("compare")
    if cmp_res:
        tag = "OK" if cmp_res["ok"] else "ERREUR"
        mode = " + --apply" if cmp_res.get("applied") else ""
        lines.append(f"\n[COMPARE{mode}] {tag}")
        for hl in cmp_res.get("highlights", []):
            lines.append(f"  {hl}")
        if cmp_res.get("report_txt"):
            lines.append(f"  Rapport: {cmp_res['report_txt']}")
        if cmp_res.get("error"):
            lines.append(f"  {cmp_res['error']}")

    build_res = result.get("build")
    if build_res:
        tag = "OK" if build_res["ok"] else "ERREUR"
        lines.append(
            f"\n[BUILD v{build_res['version']} ({build_res['device']})] {tag}"
        )
        if build_res.get("artifact"):
            lines.append(f"  Artefact: {build_res['artifact']}")
        if build_res.get("error"):
            lines.append(f"  {build_res['error']}")

    deploy_res = result.get("deploy")
    if deploy_res:
        tag = "OK" if deploy_res["ok"] else "ERREUR"
        mode = " (DRY-RUN)" if deploy_res.get("dry_run") else ""
        lines.append(
            f"\n[DEPLOY STORE v{deploy_res['version']}{mode}] {tag}"
        )
        if deploy_res.get("notes_fields_filled"):
            lines.append(f"  Notes remplies ({deploy_res['notes_fields_filled']} champ(s))")
        if deploy_res.get("screenshot"):
            lines.append(f"  Capture: {deploy_res['screenshot']}")
        if deploy_res.get("error"):
            lines.append(f"  {deploy_res['error']}")

    return "\n".join(lines)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Pipeline complet pour Telegram : récupère Garmin + SmartRow, "
            "vérifie qu'il s'agit de la même séance, compare (+ --apply), "
            "incrémente la version, rebuilde et déploie l'application Garmin sur le Store."
        )
    )
    parser.add_argument("--limit", type=int, default=3, help="Séances max à récupérer par source (défaut: 3).")
    parser.add_argument("--tolerance-min", type=float, default=15.0, help="Écart max au départ en minutes (défaut: 15).")
    parser.add_argument("--min-overlap-sec", type=float, default=120.0, help="Chevauchement minimal en secondes (défaut: 120).")
    parser.add_argument("--no-apply", action="store_true", help="Compare sans appliquer les constantes dans WristRowerEstimator.mc.")
    parser.add_argument("--no-build", action="store_true", help="Ne rebuilde pas l'application Garmin.")
    parser.add_argument("--no-deploy", action="store_true", help="Ne déploie pas le package .iq sur le Connect IQ Store.")
    parser.add_argument("--dry-run-deploy", action="store_true", help="Prépare l'upload sur le Store sans cliquer sur le bouton final de soumission.")
    parser.add_argument("--headful", action="store_true", help="Affiche le navigateur Playwright pendant le déploiement Store.")
    parser.add_argument("--release-notes", type=str, default="", help="Texte personnalisé des notes de version (What's New).")
    parser.add_argument("--login-garmin-store", action="store_true", help="Ouvre un navigateur visible pour sauvegarder la session Garmin Connect IQ Store.")
    parser.add_argument("--version", type=str, default="", help="Version cible explicite (sinon incrément patch auto).")
    parser.add_argument("--device", type=str, default="", help="Appareil unique pour build rapide (.prg), ex: fenix7.")
    parser.add_argument("--json", action="store_true", help="Sortie JSON structurée sur stdout.")
    return parser


def _emit(result: dict[str, Any], as_json: bool) -> int:
    if as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(format_telegram_summary(result))
    return 0 if result["ok"] else 1


def main(argv: list[str] | None = None) -> int:
    _configure_stdout()
    args = build_parser().parse_args(argv)
    settings = load_settings()

    if args.login_garmin_store:
        login_res = login_garmin_store(settings)
        if args.json:
            print(json.dumps(login_res, ensure_ascii=False, indent=2))
        elif login_res.get("ok"):
            print(login_res.get("message", "OK"))
        else:
            print(login_res.get("error", "Erreur"))
        return 0 if login_res.get("ok") else 1

    result: dict[str, Any] = {
        "ok": False,
        "fetch": [],
        "pair": None,
        "compare": None,
        "build": None,
        "deploy": None,
        "error": None,
    }

    # 1. Fetch Garmin + SmartRow
    reports: list[SourceReport] = [
        fetch_garmin_workouts(settings, limit=args.limit),
        fetch_smartrow_workouts(settings, limit=args.limit),
    ]
    copy_items_to_dir(reports, settings.copy_to_dir)
    result["fetch"] = [r.to_dict() for r in reports]

    if not all(r.ok for r in reports):
        result["error"] = "Échec de récupération sur au moins une source."
        return _emit(result, args.json)

    # 2. Verify matching session pair among fetched files
    garmin_paths = [
        Path(it.copied_path or it.path)
        for it in reports[0].items
        if it.status in ("downloaded", "skipped") and (it.copied_path or it.path)
    ]
    smartrow_paths = [
        Path(it.copied_path or it.path)
        for it in reports[1].items
        if it.status in ("downloaded", "skipped") and (it.copied_path or it.path)
    ]
    pair = find_latest_matching_pair(
        garmin_paths,
        smartrow_paths,
        tolerance_min=args.tolerance_min,
        min_overlap_s=args.min_overlap_sec,
    )
    if pair is None:
        result["error"] = (
            "Aucune paire Garmin/SmartRow correspondante trouvée parmi les "
            f"{args.limit} dernières séances (tolérance ±{args.tolerance_min} min, "
            f"chevauchement ≥ {args.min_overlap_sec}s). Recalibration et build annulés."
        )
        return _emit(result, args.json)

    result["pair"] = pair.to_dict()

    # 3. Compare (+ --apply by default)
    cmp_res = run_compare_apply(apply_changes=not args.no_apply)
    result["compare"] = cmp_res
    if not cmp_res["ok"]:
        result["error"] = "Échec de compare_rowing.py."
        return _emit(result, args.json)

    # 4. Bump version & rebuild Garmin app
    if not args.no_build:
        try:
            current_ver = read_manifest_version()
            target_ver = args.version.strip() or bump_patch_version(current_ver)
        except Exception as exc:
            result["error"] = f"Impossible de déterminer la version : {exc}"
            return _emit(result, args.json)

        build_res = run_garmin_build(target_ver, device=args.device.strip())
        result["build"] = build_res
        if not build_res["ok"]:
            result["error"] = f"Échec du build Garmin v{target_ver}."
            return _emit(result, args.json)

        # 5. Deploy `.iq` package to Garmin Connect IQ Store (unless skipped)
        if not args.no_deploy and not args.device.strip():
            artifact_raw = build_res.get("artifact")
            iq_path = (
                Path(artifact_raw)
                if artifact_raw
                else (REPO_ROOT / "garmin" / "bin" / f"RowerApp-{target_ver}.iq")
            )
            deploy_res = deploy_garmin_store(
                settings=settings,
                iq_path=iq_path,
                version=target_ver,
                release_notes=args.release_notes,
                headful=args.headful,
                dry_run=args.dry_run_deploy,
            )
            result["deploy"] = deploy_res
            if not deploy_res["ok"]:
                result["error"] = f"Échec du déploiement Store v{target_ver}."
                return _emit(result, args.json)

    result["ok"] = True
    return _emit(result, args.json)


if __name__ == "__main__":
    raise SystemExit(main())
