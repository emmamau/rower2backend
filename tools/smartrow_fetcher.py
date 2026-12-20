"""WaterRower SmartRow workout fetcher using Playwright."""

from __future__ import annotations

import re
from datetime import datetime
from typing import Any

from .config import Settings, SourceReport, WorkoutItem

MONTH_MAP = {
    "jan": 1, "january": 1, "janv": 1, "janvier": 1,
    "feb": 2, "february": 2, "fév": 2, "fev": 2, "février": 2, "fevrier": 2,
    "mar": 3, "march": 3, "mars": 3,
    "apr": 4, "april": 4, "avr": 4, "avril": 4,
    "may": 5, "mai": 5,
    "jun": 6, "june": 6, "juin": 6,
    "jul": 7, "july": 7, "juil": 7, "juillet": 7,
    "aug": 8, "august": 8, "août": 8, "aout": 8,
    "sep": 9, "sept": 9, "september": 9, "septembre": 9,
    "oct": 10, "october": 10, "octobre": 10,
    "nov": 11, "november": 11, "novembre": 11,
    "dec": 12, "december": 12, "déc": 12, "décembre": 12, "decembre": 12,
}


def _apply_ampm(hour: int, ampm: str | None) -> int:
    if not ampm:
        return hour
    marker = ampm.strip().upper()
    if marker == "PM" and hour < 12:
        return hour + 12
    if marker == "AM" and hour == 12:
        return 0
    return hour


def parse_smartrow_timestamp(text: str) -> tuple[str, str] | None:
    """Parse a date/time from SmartRow table text or filename into `(stamp, display)`."""
    if not text:
        return None

    clean = re.sub(r"\s+", " ", text).strip()

    # ISO-like: 2026-12-19 19:40:12 or 2026-12-19T19:40
    m = re.search(
        r"(?P<y>\d{4})[-/](?P<mo>\d{2})[-/](?P<d>\d{2})[ T_](?P<h>\d{2}):(?P<mi>\d{2})(?::(?P<s>\d{2}))?",
        clean,
    )
    if m:
        y, mo, d, h, mi, s = (
            int(m.group("y")),
            int(m.group("mo")),
            int(m.group("d")),
            int(m.group("h")),
            int(m.group("mi")),
            int(m.group("s") or 0),
        )
        dt = datetime(y, mo, d, h, mi, s)
        return dt.strftime("%Y%m%d-%H%M"), dt.strftime("%Y-%m-%d %H:%M:%S")

    # Compact filename stamp: 20261219-1940 or 20261219_194055
    m = re.search(
        r"(?P<y>20\d{2})(?P<mo>\d{2})(?P<d>\d{2})[-_T]?(?P<h>\d{2})(?P<mi>\d{2})(?P<s>\d{2})?",
        clean,
    )
    if m:
        y, mo, d, h, mi, s = (
            int(m.group("y")),
            int(m.group("mo")),
            int(m.group("d")),
            int(m.group("h")),
            int(m.group("mi")),
            int(m.group("s") or 0),
        )
        try:
            dt = datetime(y, mo, d, h, mi, s)
            return dt.strftime("%Y%m%d-%H%M"), dt.strftime("%Y-%m-%d %H:%M:%S")
        except ValueError:
            pass

    # European numeric: 19/12/2026 19:40(:12) or 19-12-2026 19:40
    m = re.search(
        r"(?P<d>\d{1,2})[./-](?P<mo>\d{1,2})[./-](?P<y>\d{4})[, ]+(?P<h>\d{1,2}):(?P<mi>\d{2})(?::(?P<s>\d{2}))?(?:\s*(?P<ampm>[AP]M))?",
        clean,
        re.IGNORECASE,
    )
    if m:
        d, mo, y, h, mi, s = (
            int(m.group("d")),
            int(m.group("mo")),
            int(m.group("y")),
            _apply_ampm(int(m.group("h")), m.group("ampm")),
            int(m.group("mi")),
            int(m.group("s") or 0),
        )
        try:
            dt = datetime(y, mo, d, h, mi, s)
            return dt.strftime("%Y%m%d-%H%M"), dt.strftime("%Y-%m-%d %H:%M:%S")
        except ValueError:
            pass

    # Named month: "19 Dec 2026 19:40" or "Dec 19, 2026 7:55 PM"
    m = re.search(
        r"(?P<d>\d{1,2})\s+(?P<mon>[A-Za-zÀ-ÿ]+)\.?\s+(?P<y>\d{4})[, ]+(?P<h>\d{1,2}):(?P<mi>\d{2})(?::(?P<s>\d{2}))?(?:\s*(?P<ampm>[AP]M))?",
        clean,
        re.IGNORECASE,
    )
    if not m:
        m = re.search(
            r"(?P<mon>[A-Za-zÀ-ÿ]+)\.?\s+(?P<d>\d{1,2}),?\s+(?P<y>\d{4})[, ]+(?P<h>\d{1,2}):(?P<mi>\d{2})(?::(?P<s>\d{2}))?(?:\s*(?P<ampm>[AP]M))?",
            clean,
            re.IGNORECASE,
        )
    if m:
        mon_key = m.group("mon").strip(".").lower()
        mo = MONTH_MAP.get(mon_key)
        if mo:
            dt = datetime(
                int(m.group("y")),
                mo,
                int(m.group("d")),
                _apply_ampm(int(m.group("h")), m.group("ampm")),
                int(m.group("mi")),
                int(m.group("s") or 0),
            )
            return dt.strftime("%Y%m%d-%H%M"), dt.strftime("%Y-%m-%d %H:%M:%S")

    return None


def extract_duration_text(text: str) -> str:
    """Extract a duration string like `HH:MM:SS` or `MM:SS` from a row text."""
    # Prefer HH:MM:SS first.
    m = re.search(r"\b(\d{1,2}:\d{2}:\d{2})\b", text)
    if m:
        return m.group(1)
    # Then MM:SS that is not preceded by a date hour like "19:40".
    candidates = re.findall(r"\b(\d{1,2}:\d{2})\b", text)
    if len(candidates) >= 2:
        return candidates[-1]
    if candidates:
        return candidates[0]
    return "n/a"


def build_smartrow_filename(stamp: str) -> str:
    """Build `smartRow-YYYYMMDD-HHMM.csv`."""
    return f"smartRow-{stamp}.csv"


def _is_login_page(page: Any) -> bool:
    url = (page.url or "").lower()
    if any(token in url for token in ("login", "sign-in", "signin", "auth")):
        return True
    try:
        pw_inputs = page.locator('input[type="password"]')
        if pw_inputs.count() > 0 and pw_inputs.first.is_visible():
            return True
    except Exception:
        pass
    return False


def _wait_for_portal_scope(page: Any, timeout_ms: int = 25000) -> Any:
    """SmartRow embeds the MY SESSIONS Angular app inside a `/portal/` iframe."""
    elapsed = 0
    step = 500
    while elapsed < timeout_ms:
        for frame in page.frames:
            if "/portal/" in (frame.url or "").lower():
                try:
                    if frame.locator("tbody tr").count() > 0:
                        return frame
                except Exception:
                    pass
        page.wait_for_timeout(step)
        elapsed += step
    for frame in page.frames:
        if "/portal/" in (frame.url or "").lower():
            return frame
    return page


def _locate_session_rows(scope: Any) -> Any:
    """Find data rows inside the `MY SESSIONS` table/section."""
    candidates = [
        scope.locator("tbody tr"),
        scope.locator('xpath=//*[contains(translate(normalize-space(text()), "abcdefghijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOPQRSTUVWXYZ"), "MY SESSIONS")]/following::table[1]//tbody/tr'),
        scope.locator("table tbody tr"),
    ]
    for locator in candidates:
        try:
            if locator.count() > 0:
                return locator
        except Exception:
            continue
    return scope.locator("tbody tr")


def _click_export_trigger(scope: Any, row: Any) -> None:
    """Open the export modal for a given SmartRow session row."""
    row_triggers = [
        row.locator("span.download-link"),
        row.get_by_role("button", name=re.compile(r"export|download|csv", re.I)),
        row.locator("button, a, span").filter(has_text=re.compile(r"export|download|csv", re.I)),
        row.locator('[title*="export" i], [title*="download" i], [aria-label*="export" i], [aria-label*="download" i]'),
    ]
    for loc in row_triggers:
        try:
            if loc.count() > 0 and loc.first.is_visible():
                loc.first.click()
                return
        except Exception:
            continue

    row.click()
    scope.wait_for_timeout(400)
    page_export = scope.get_by_role("button", name=re.compile(r"export|download", re.I))
    if page_export.count() > 0 and page_export.first.is_visible():
        page_export.first.click()
        return
    alt_export = scope.get_by_text(re.compile(r"^\s*export\s*$", re.I))
    if alt_export.count() > 0 and alt_export.first.is_visible():
        alt_export.first.click()


def _find_csv_export_option(scope: Any) -> Any:
    """Locate the `Spreadsheet / .csv file` option inside the SmartRow export dialog."""
    dialog = scope.locator("mat-dialog-container, [role='dialog']")
    if dialog.count() > 0:
        for selector in (
            dialog.get_by_text(".csv file", exact=False),
            dialog.get_by_text("Spreadsheet", exact=False),
        ):
            if selector.count() > 0:
                return selector.first
    for selector in (
        scope.get_by_text(".csv file", exact=False),
        scope.get_by_text("Spreadsheet", exact=False),
        scope.get_by_text("Spreadsheet .csv file", exact=False),
    ):
        if selector.count() > 0:
            return selector.first
    return scope.get_by_text(".csv file", exact=False).first


def _close_modal_if_open(scope: Any) -> None:
    try:
        dialog = scope.locator("mat-dialog-container, [role='dialog']")
        close_btn = (
            dialog.get_by_role("button", name=re.compile(r"close|fermer|cancel|annuler|×|✕", re.I))
            if dialog.count() > 0
            else scope.get_by_role("button", name=re.compile(r"close|fermer|cancel|annuler|×|✕", re.I))
        )
        if close_btn.count() > 0 and close_btn.first.is_visible():
            close_btn.first.click()
            scope.wait_for_timeout(250)
            return
    except Exception:
        pass
    try:
        scope.page.keyboard.press("Escape")
        scope.wait_for_timeout(250)
    except Exception:
        pass


def login_smartrow(settings: Settings) -> None:
    """Open a visible Chromium browser so the user can log in once and save state."""
    from playwright.sync_api import sync_playwright

    settings.smartrow_state_file.parent.mkdir(parents=True, exist_ok=True)
    with sync_playwright() as p:
        browser = p.chromium.launch(headless=False)
        context = browser.new_context()
        page = context.new_page()
        page.goto(settings.smartrow_workouts_url, wait_until="domcontentloaded")
        print(
            "[SmartRow] Connecte-toi dans la fenêtre Chromium ouverte, "
            "puis vérifie que la page MY SESSIONS est bien affichée."
        )
        input("Appuie sur Entrée ici une fois connecté pour sauvegarder la session... ")
        context.storage_state(path=str(settings.smartrow_state_file))
        browser.close()
    print(f"[SmartRow] Session sauvegardée dans : {settings.smartrow_state_file}")


def fetch_smartrow_workouts(
    settings: Settings,
    limit: int = 2,
) -> SourceReport:
    """Download the latest SmartRow workout CSVs headlessly via Playwright."""
    report = SourceReport(source="smartrow")
    if not settings.smartrow_state_file.exists():
        report.ok = False
        report.error = (
            f"Session SmartRow absente ({settings.smartrow_state_file}). "
            "Lance d'abord : python tools/fetch_workouts.py --login-smartrow"
        )
        return report

    settings.output_dir.mkdir(parents=True, exist_ok=True)

    try:
        from playwright.sync_api import TimeoutError as PlaywrightTimeoutError
        from playwright.sync_api import sync_playwright
    except Exception as exc:
        report.ok = False
        report.error = f"Playwright indisponible : {exc}"
        return report

    try:
        with sync_playwright() as p:
            browser = p.chromium.launch(headless=True)
            context = browser.new_context(
                storage_state=str(settings.smartrow_state_file),
                accept_downloads=True,
            )
            page = context.new_page()
            page.goto(settings.smartrow_workouts_url, wait_until="domcontentloaded", timeout=30000)

            if _is_login_page(page):
                browser.close()
                report.ok = False
                report.error = (
                    "Session SmartRow expirée (redirection vers la page de connexion). "
                    "Relance : python tools/fetch_workouts.py --login-smartrow"
                )
                return report

            scope = _wait_for_portal_scope(page, timeout_ms=25000)
            rows = _locate_session_rows(scope)
            total_rows = rows.count()
            if total_rows == 0:
                browser.close()
                report.ok = False
                report.error = (
                    "Tableau MY SESSIONS introuvable ou vide sur SmartRow "
                    "(la session a peut-être expiré ou la structure de la page a changé)."
                )
                return report

            count = min(limit, total_rows)
            for idx in range(count):
                row = rows.nth(idx)
                row_text = (row.inner_text() or "").strip()
                parsed = parse_smartrow_timestamp(row_text)
                duration_str = extract_duration_text(row_text)

                if parsed:
                    stamp, display_date = parsed
                    prelim_path = settings.output_dir / build_smartrow_filename(stamp)
                    if prelim_path.exists():
                        report.items.append(
                            WorkoutItem(
                                source="smartrow",
                                status="skipped",
                                date=display_date,
                                duration=duration_str,
                                path=str(prelim_path),
                                message="déjà présent",
                            )
                        )
                        continue

                try:
                    _click_export_trigger(scope, row)
                    page.wait_for_timeout(400)
                    csv_option = _find_csv_export_option(scope)
                    csv_option.wait_for(state="visible", timeout=10000)
                    with page.expect_download(timeout=20000) as download_info:
                        csv_option.click()
                    download = download_info.value

                    if not parsed:
                        parsed = parse_smartrow_timestamp(download.suggested_filename or "")
                    if parsed:
                        stamp, display_date = parsed
                    else:
                        now = datetime.now()
                        stamp = now.strftime("%Y%m%d-%H%M")
                        display_date = now.strftime("%Y-%m-%d %H:%M:%S")

                    target_path = settings.output_dir / build_smartrow_filename(stamp)
                    if target_path.exists():
                        report.items.append(
                            WorkoutItem(
                                source="smartrow",
                                status="skipped",
                                date=display_date,
                                duration=duration_str,
                                path=str(target_path),
                                message="déjà présent",
                            )
                        )
                    else:
                        download.save_as(str(target_path))
                        report.items.append(
                            WorkoutItem(
                                source="smartrow",
                                status="downloaded",
                                date=display_date,
                                duration=duration_str,
                                path=str(target_path),
                            )
                        )
                except PlaywrightTimeoutError as exc:
                    report.ok = False
                    report.items.append(
                        WorkoutItem(
                            source="smartrow",
                            status="error",
                            date=parsed[1] if parsed else "n/a",
                            duration=duration_str,
                            message=f"Timeout lors de l'export CSV (session # {idx + 1}) : {exc}",
                        )
                    )
                except Exception as exc:
                    report.ok = False
                    report.items.append(
                        WorkoutItem(
                            source="smartrow",
                            status="error",
                            date=parsed[1] if parsed else "n/a",
                            duration=duration_str,
                            message=f"Erreur lors de l'export CSV (session # {idx + 1}) : {exc}",
                        )
                    )
                finally:
                    _close_modal_if_open(scope)

            browser.close()
    except Exception as exc:
        report.ok = False
        report.error = f"Erreur Playwright SmartRow : {exc}"

    return report
