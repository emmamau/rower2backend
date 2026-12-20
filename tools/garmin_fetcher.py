"""Garmin Connect workout fetcher using garminconnect and garth."""

from __future__ import annotations

import getpass
import io
import json
import re
import zipfile
from datetime import datetime
from typing import Any

from .config import Settings, SourceReport, WorkoutItem, format_duration

ROWING_TYPE_KEYS = {
    "indoor_rowing",
    "rowing",
    "rowing_v2",
    "virtual_row",
}


def is_rowing_activity(activity: dict[str, Any]) -> bool:
    """Return True if the Garmin activity looks like rowing / indoor rowing."""
    activity_type = activity.get("activityType") or {}
    type_key = str(activity_type.get("typeKey") or "").strip().lower()
    if not type_key:
        return False
    return type_key in ROWING_TYPE_KEYS or "row" in type_key


def parse_garmin_start_time(activity: dict[str, Any]) -> tuple[str, str]:
    """Return `(filename_stamp, display_date)` from a Garmin activity dict."""
    raw = (
        activity.get("startTimeLocal")
        or activity.get("startTimeGMT")
        or ""
    )
    raw_str = str(raw).strip()
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%d %H:%M:%S.%f"):
        try:
            dt = datetime.strptime(raw_str, fmt)
            return dt.strftime("%Y%m%d-%H%M"), dt.strftime("%Y-%m-%d %H:%M:%S")
        except ValueError:
            continue

    match = re.search(r"(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2}))?", raw_str)
    if match:
        y, mo, d, h, mi, s = match.groups()
        return f"{y}{mo}{d}-{h}{mi}", f"{y}-{mo}-{d} {h}:{mi}:{s or '00'}"

    return "00000000-0000", raw_str or "n/a"


def build_garmin_filename(activity: dict[str, Any]) -> str:
    """Build `garmin-YYYYMMDD-HHMM.fit`."""
    stamp, _ = parse_garmin_start_time(activity)
    return f"garmin-{stamp}.fit"


def extract_fit_from_zip(raw_bytes: bytes) -> bytes:
    """Extract the first `.fit` file from a Garmin ORIGINAL zip archive."""
    if not zipfile.is_zipfile(io.BytesIO(raw_bytes)):
        # Some edge cases return raw FIT bytes directly.
        if len(raw_bytes) >= 12 and raw_bytes[8:12] == b".FIT":
            return raw_bytes
        raise ValueError("L'archive téléchargée depuis Garmin n'est pas un ZIP valide.")

    with zipfile.ZipFile(io.BytesIO(raw_bytes)) as zf:
        fit_names = [
            name for name in zf.namelist()
            if name.lower().endswith(".fit")
        ]
        if not fit_names:
            raise ValueError(
                f"Aucun fichier .fit trouvé dans l'archive Garmin ({zf.namelist()})."
            )
        return zf.read(fit_names[0])


def _prompt_mfa() -> str:
    return input("Code 2FA / MFA Garmin Connect : ").strip()


MFA_STATE_FILENAME = "mfa_state.json"


def _save_garmin_tokens(client: Any, token_dir: Any) -> None:
    if hasattr(client, "garth") and hasattr(client.garth, "dump"):
        client.garth.dump(str(token_dir))
    else:
        client.client.dump(str(token_dir))


def login_garmin(settings: Settings, mfa_code: str | None = None) -> None:
    """Two-step Garmin Connect login saving OAuth tokens without stdin prompts for MFA."""
    from garminconnect import Garmin

    token_dir = settings.garmin_token_dir
    mfa_state_file = token_dir / MFA_STATE_FILENAME

    if mfa_code is not None:
        code = mfa_code.strip()
        if not code:
            raise ValueError("Le code --mfa-code ne peut pas être vide.")
        if not mfa_state_file.exists():
            raise RuntimeError(
                f"Aucun état MFA en attente ({mfa_state_file}). "
                "Lance d'abord : .\\run_fetch_workouts.bat --login-garmin"
            )
        client_state = json.loads(mfa_state_file.read_text(encoding="utf-8"))
        client = Garmin()
        client.resume_login(client_state, code)
        _save_garmin_tokens(client, token_dir)
        mfa_state_file.unlink(missing_ok=True)
        print(f"[Garmin] Session sauvegardée dans : {token_dir}")
        return

    email = settings.garmin_email or input("Email Garmin Connect : ").strip()
    password = settings.garmin_password or getpass.getpass("Mot de passe Garmin Connect : ")
    if not email or not password:
        raise ValueError("GARMIN_EMAIL et GARMIN_PASSWORD sont requis pour la connexion.")

    token_dir.mkdir(parents=True, exist_ok=True)
    client = Garmin(email=email, password=password, is_cn=False, return_on_mfa=True)
    status, client_state = client.login()
    if status == "needs_mfa":
        mfa_state_file.write_text(json.dumps(client_state), encoding="utf-8")
        print(
            "[Garmin] Code 2FA / MFA demandé par Garmin.\n"
            f"État temporaire sauvegardé dans : {mfa_state_file}\n"
            "Une fois le code reçu (SMS / email / appli), lance :\n"
            "  .\\run_fetch_workouts.bat --login-garmin --mfa-code TON_CODE"
        )
        return

    mfa_state_file.unlink(missing_ok=True)
    _save_garmin_tokens(client, token_dir)
    print(f"[Garmin] Session sauvegardée dans : {token_dir}")


def _load_authenticated_client(settings: Settings) -> Any:
    from garminconnect import Garmin

    token_dir = settings.garmin_token_dir
    if not token_dir.exists() or not any(token_dir.iterdir()):
        raise RuntimeError(
            f"Session Garmin absente ({token_dir}). "
            "Lance d'abord : python tools/fetch_workouts.py --login-garmin"
        )

    client = Garmin()
    try:
        client.login(str(token_dir))
    except Exception as exc:
        raise RuntimeError(
            "Session Garmin expirée ou invalide. "
            "Relance : python tools/fetch_workouts.py --login-garmin "
            f"(détail : {exc})"
        ) from exc
    return client


def fetch_garmin_workouts(
    settings: Settings,
    limit: int = 2,
    all_types: bool = False,
) -> SourceReport:
    """Download the latest Garmin Connect workouts as raw `.fit` files."""
    report = SourceReport(source="garmin")
    try:
        from garminconnect import Garmin

        client = _load_authenticated_client(settings)
    except Exception as exc:
        report.ok = False
        report.error = str(exc)
        return report

    settings.output_dir.mkdir(parents=True, exist_ok=True)

    selected: list[dict[str, Any]] = []
    start = 0
    batch_size = max(20, limit * 5)
    max_scan = 120

    try:
        while len(selected) < limit and start < max_scan:
            batch = client.get_activities(start, batch_size) or []
            if not batch:
                break
            for act in batch:
                if all_types or is_rowing_activity(act):
                    selected.append(act)
                    if len(selected) >= limit:
                        break
            if len(batch) < batch_size:
                break
            start += len(batch)
    except Exception as exc:
        report.ok = False
        report.error = (
            "Impossible de lister les activités Garmin (session peut-être expirée). "
            f"Détail : {exc}"
        )
        return report

    if not selected:
        scope_label = "activité" if all_types else "séance d'aviron indoor"
        report.ok = False
        report.error = f"Aucune {scope_label} trouvée sur Garmin Connect."
        return report

    for act in selected:
        activity_id = str(act.get("activityId") or "").strip()
        _, display_date = parse_garmin_start_time(act)
        duration_str = format_duration(act.get("duration"))
        name = str(act.get("activityName") or "").strip() or None
        filename = build_garmin_filename(act)
        target_path = settings.output_dir / filename

        if target_path.exists():
            report.items.append(
                WorkoutItem(
                    source="garmin",
                    status="skipped",
                    date=display_date,
                    duration=duration_str,
                    path=str(target_path),
                    activity_id=activity_id,
                    name=name,
                    message="déjà présent",
                )
            )
            continue

        try:
            raw_zip = client.download_activity(
                activity_id,
                dl_fmt=Garmin.ActivityDownloadFormat.ORIGINAL,
            )
            fit_bytes = extract_fit_from_zip(raw_zip)
            target_path.write_bytes(fit_bytes)
            report.items.append(
                WorkoutItem(
                    source="garmin",
                    status="downloaded",
                    date=display_date,
                    duration=duration_str,
                    path=str(target_path),
                    activity_id=activity_id,
                    name=name,
                )
            )
        except Exception as exc:
            report.ok = False
            report.items.append(
                WorkoutItem(
                    source="garmin",
                    status="error",
                    date=display_date,
                    duration=duration_str,
                    path=str(target_path),
                    activity_id=activity_id,
                    name=name,
                    message=str(exc),
                )
            )

    return report
