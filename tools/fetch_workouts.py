"""CLI entry point to fetch latest indoor rowing workouts from Garmin & SmartRow."""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

# Support direct execution via `python tools/fetch_workouts.py`
if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from tools.config import REPO_ROOT, SourceReport, load_settings
from tools.garmin_fetcher import fetch_garmin_workouts, login_garmin
from tools.smartrow_fetcher import fetch_smartrow_workouts, login_smartrow


def _configure_stdout() -> None:
    if hasattr(sys.stdout, "reconfigure"):
        try:
            sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Récupère automatiquement les dernières séances d'aviron indoor "
            "depuis Garmin Connect (.fit) et WaterRower SmartRow (.csv)."
        )
    )
    parser.add_argument(
        "--limit",
        type=int,
        default=2,
        help="Nombre maximum de séances à récupérer par source (défaut: 2).",
    )
    parser.add_argument(
        "--source",
        choices=("all", "garmin", "smartrow"),
        default="all",
        help="Source à interroger : all, garmin ou smartrow (défaut: all).",
    )
    parser.add_argument(
        "--all-types",
        action="store_true",
        help="Côté Garmin, inclut tous les types d'activités (sinon aviron indoor uniquement).",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Affiche le résumé au format JSON sur stdout.",
    )
    parser.add_argument(
        "--login-garmin",
        action="store_true",
        help="Lance la connexion Garmin Connect (en 2 étapes si 2FA activé) et sauvegarde les tokens.",
    )
    parser.add_argument(
        "--mfa-code",
        type=str,
        default=None,
        help="Code 2FA / MFA Garmin pour finaliser la connexion sans saisie interactive.",
    )
    parser.add_argument(
        "--login-smartrow",
        action="store_true",
        help="Ouvre un navigateur visible pour se connecter à SmartRow et sauvegarder la session.",
    )
    parser.add_argument(
        "--run-compare",
        action="store_true",
        help="Lance run_compare_rowing.bat après la copie des fichiers dans COPY_TO_DIR (ex. data/).",
    )
    return parser


def copy_items_to_dir(reports: list[SourceReport], target_dir: Path | None) -> None:
    """Copy downloaded/existing workout files into `target_dir`."""
    if not target_dir:
        return
    target_dir.mkdir(parents=True, exist_ok=True)
    for report in reports:
        for item in report.items:
            if item.status not in ("downloaded", "skipped") or not item.path:
                continue
            src = Path(item.path)
            if not src.exists():
                continue
            dest = target_dir / src.name
            try:
                if src.resolve() != dest.resolve():
                    shutil.copy2(src, dest)
                item.copied_path = str(dest)
            except Exception as exc:
                item.status = "error"
                item.message = f"Échec copie vers {dest} : {exc}"
                report.ok = False


def run_compare_script(bat_path: Path | None = None) -> tuple[bool, int, str]:
    """Execute `run_compare_rowing.bat` non-interactively (avoiding `pause`)."""
    script = bat_path or (REPO_ROOT / "run_compare_rowing.bat")
    if not script.exists():
        return False, 1, f"Script introuvable : {script}"
    try:
        proc = subprocess.run(
            ["cmd.exe", "/c", str(script)],
            cwd=str(script.parent),
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            check=False,
        )
        output = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")
        return proc.returncode == 0, proc.returncode, output.strip()
    except Exception as exc:
        return False, 1, str(exc)


def format_text_summary(
    reports: list[SourceReport],
    compare_result: tuple[bool, int, str] | None = None,
) -> str:
    """Format a compact, Telegram-friendly summary."""
    status_labels = {
        "downloaded": "OK (téléchargé)",
        "skipped": "OK (déjà présent)",
        "error": "ERREUR",
    }
    lines: list[str] = ["=== Résumé récupération séances ==="]
    for report in reports:
        header_status = "OK" if report.ok else "ERREUR"
        lines.append(f"\n[{report.source.upper()}] Statut : {header_status}")
        if report.error:
            lines.append(f"  Erreur : {report.error}")
        for item in report.items:
            label = status_labels.get(item.status, item.status)
            parts = [f"  - {label}"]
            if item.date:
                parts.append(f"Date: {item.date}")
            if item.duration:
                parts.append(f"Durée: {item.duration}")
            lines.append(" | ".join(parts))
            if item.path:
                lines.append(f"    Fichier : {item.path}")
            if item.copied_path:
                lines.append(f"    Copié   : {item.copied_path}")
            if item.message and item.status == "error":
                lines.append(f"    Détail  : {item.message}")
    if compare_result is not None:
        ok, code, output = compare_result
        lines.append(
            f"\n[COMPARE] Statut : {'OK' if ok else 'ERREUR'} (code {code})"
        )
        if output:
            lines.append(output)
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    _configure_stdout()
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.limit < 1:
        parser.error("--limit doit être >= 1")

    settings = load_settings()

    if args.login_garmin or args.mfa_code is not None or args.login_smartrow:
        try:
            if args.login_garmin or args.mfa_code is not None:
                login_garmin(settings, mfa_code=args.mfa_code)
            if args.login_smartrow:
                login_smartrow(settings)
            return 0
        except Exception as exc:
            print(f"ERREUR authentification : {exc}", file=sys.stderr)
            return 1

    reports: list[SourceReport] = []
    if args.source in ("all", "garmin"):
        reports.append(
            fetch_garmin_workouts(
                settings,
                limit=args.limit,
                all_types=args.all_types,
            )
        )
    if args.source in ("all", "smartrow"):
        reports.append(
            fetch_smartrow_workouts(
                settings,
                limit=args.limit,
            )
        )

    copy_items_to_dir(reports, settings.copy_to_dir)

    compare_result: tuple[bool, int, str] | None = None
    if args.run_compare:
        compare_result = run_compare_script()

    overall_ok = all(r.ok for r in reports) and (
        compare_result[0] if compare_result is not None else True
    )

    if args.json:
        payload: dict[str, object] = {
            "ok": overall_ok,
            "output_dir": str(settings.output_dir),
            "copy_to_dir": str(settings.copy_to_dir) if settings.copy_to_dir else None,
            "sources": [r.to_dict() for r in reports],
        }
        if compare_result is not None:
            payload["compare"] = {
                "ok": compare_result[0],
                "exit_code": compare_result[1],
                "output": compare_result[2],
            }
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        print(format_text_summary(reports, compare_result=compare_result))

    return 0 if overall_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
