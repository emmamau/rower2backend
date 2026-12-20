"""Configuration loading and shared data models for workout fetching."""

from __future__ import annotations

import os
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Literal

from dotenv import load_dotenv

REPO_ROOT = Path(__file__).resolve().parent.parent

WorkoutStatus = Literal["downloaded", "skipped", "error"]


def _resolve_path(raw: str, base_dir: Path) -> Path:
    path = Path(raw).expanduser()
    if path.is_absolute():
        return path
    return (base_dir / path).resolve()


@dataclass(frozen=True)
class Settings:
    garmin_email: str
    garmin_password: str
    garmin_token_dir: Path
    smartrow_workouts_url: str
    smartrow_state_file: Path
    output_dir: Path
    garmin_store_dashboard_url: str = "https://apps.garmin.com/developer/dashboard"
    garmin_store_state_file: Path = REPO_ROOT / "tokens" / "garmin_store_state.json"
    copy_to_dir: Path | None = None


@dataclass
class WorkoutItem:
    source: str
    status: WorkoutStatus
    date: str = ""
    duration: str = ""
    path: str | None = None
    copied_path: str | None = None
    activity_id: str | None = None
    name: str | None = None
    message: str | None = None

    def to_dict(self) -> dict[str, object]:
        return asdict(self)


@dataclass
class SourceReport:
    source: str
    ok: bool = True
    error: str | None = None
    items: list[WorkoutItem] = field(default_factory=list)

    def to_dict(self) -> dict[str, object]:
        return {
            "source": self.source,
            "ok": self.ok,
            "error": self.error,
            "items": [item.to_dict() for item in self.items],
        }


def load_settings(env_path: Path | None = None) -> Settings:
    """Load settings from `.env` at the repo root (or a custom path)."""
    target_env = env_path or (REPO_ROOT / ".env")
    if target_env.exists():
        load_dotenv(dotenv_path=target_env, override=False)

    base_dir = REPO_ROOT
    return Settings(
        garmin_email=os.getenv("GARMIN_EMAIL", "").strip(),
        garmin_password=os.getenv("GARMIN_PASSWORD", "").strip(),
        garmin_token_dir=_resolve_path(
            os.getenv("GARMIN_TOKEN_DIR", "./tokens/garmin"),
            base_dir,
        ),
        smartrow_workouts_url=os.getenv(
            "SMARTROW_WORKOUTS_URL",
            "https://smartrow.fit/my-workouts/",
        ).strip(),
        smartrow_state_file=_resolve_path(
            os.getenv("SMARTROW_STATE_FILE", "./tokens/smartrow_state.json"),
            base_dir,
        ),
        output_dir=_resolve_path(
            os.getenv("OUTPUT_DIR", "./data/latest"),
            base_dir,
        ),
        garmin_store_dashboard_url=os.getenv(
            "GARMIN_STORE_DASHBOARD_URL",
            "https://apps.garmin.com/developer/dashboard",
        ).strip(),
        garmin_store_state_file=_resolve_path(
            os.getenv("GARMIN_STORE_STATE_FILE", "./tokens/garmin_store_state.json"),
            base_dir,
        ),
        copy_to_dir=_resolve_path(
            os.getenv("COPY_TO_DIR", "./data"),
            base_dir,
        )
        if os.getenv("COPY_TO_DIR", "./data").strip()
        else None,
    )


def format_duration(seconds: float | int | None) -> str:
    """Format a duration in seconds as `HH:MM:SS` or `MM:SS`."""
    if seconds is None:
        return "n/a"
    try:
        total = max(0, int(round(float(seconds))))
    except (TypeError, ValueError):
        return "n/a"

    hours, rem = divmod(total, 3600)
    minutes, secs = divmod(rem, 60)
    if hours > 0:
        return f"{hours:02d}:{minutes:02d}:{secs:02d}"
    return f"{minutes:02d}:{secs:02d}"
