"""Garmin Connect IQ Store deployer using Playwright and a persisted session.

Garmin does not expose an official public API for uploading `.iq` packages to
the Connect IQ Store. This module automates the Developer Dashboard web UI
using a saved Playwright `storage_state` file (same pattern as
`tools/smartrow_fetcher.py`).
"""

from __future__ import annotations

import re
from datetime import datetime
from pathlib import Path
from typing import Any

from .config import REPO_ROOT, Settings


def read_manifest_app_id(manifest_path: Path | None = None) -> str:
    """Read `<iq:application id="...">` from `garmin/manifest.xml`."""
    path = manifest_path or (REPO_ROOT / "garmin" / "manifest.xml")
    text = path.read_text(encoding="utf-8")
    m = re.search(r'<iq:application\b[^>]*\bid="([^"]+)"', text)
    if not m:
        raise ValueError(f"App ID introuvable dans {path}")
    return m.group(1).strip()


def default_release_notes(version: str) -> str:
    """Generate default release notes with version and current date."""
    today = datetime.now().strftime("%Y-%m-%d")
    return f"Calibration FTMS automatique et améliorations (v{version} - {today})"


def _save_debug_screenshot(page: Any, prefix: str = "garmin_store_deploy") -> str | None:
    """Save a diagnostic screenshot under `resultat/` and return its path."""
    try:
        out_dir = REPO_ROOT / "resultat"
        out_dir.mkdir(parents=True, exist_ok=True)
        stamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
        shot_path = out_dir / f"{prefix}_{stamp}.png"
        page.screenshot(path=str(shot_path), full_page=True)
        return str(shot_path)
    except Exception:
        return None


def _is_login_redirect(page: Any) -> bool:
    """Detect whether Garmin redirected to an SSO/login page."""
    url = (getattr(page, "url", "") or "").lower()
    if any(token in url for token in ("sso.garmin.com", "/signin", "/login", "/auth")):
        return True
    try:
        if page.locator('input[type="password"]').first.is_visible(timeout=500):
            return True
    except Exception:
        pass
    return False


def _is_captcha_or_challenge(page: Any) -> bool:
    """Detect anti-bot / CAPTCHA gates without attempting to bypass them."""
    try:
        url = (getattr(page, "url", "") or "").lower()
        if "challenge" in url or "captcha" in url:
            return True
        selectors = [
            'iframe[src*="recaptcha"]',
            'iframe[src*="hcaptcha"]',
            'iframe[src*="challenges.cloudflare.com"]',
            "#cf-challenge-running",
        ]
        for sel in selectors:
            if page.locator(sel).count() > 0:
                return True
    except Exception:
        pass
    return False


def _click_first_visible(page: Any, locators: list[Any], timeout_ms: int = 8000) -> bool:
    """Try clicking the first visible locator from a list."""
    for loc in locators:
        try:
            target = loc.first
            target.wait_for(state="visible", timeout=timeout_ms)
            target.click()
            return True
        except Exception:
            continue
    return False


def _launch_browser(playwright: Any, headless: bool) -> Any:
    """Launch installed Google Chrome via Playwright, falling back to bundled Chromium."""
    try:
        return playwright.chromium.launch(channel="chrome", headless=headless)
    except Exception as exc:
        print(
            f"[garmin-store] Chrome indisponible via channel='chrome' ({exc}), "
            "repli sur Chromium Playwright."
        )
        return playwright.chromium.launch(headless=headless)


def login_garmin_store(settings: Settings) -> dict[str, Any]:
    """Open a visible browser so the user can sign in and persist session state."""
    from playwright.sync_api import sync_playwright

    state_file = settings.garmin_store_state_file
    state_file.parent.mkdir(parents=True, exist_ok=True)

    print(
        f"[garmin-store] Ouverture du navigateur (channel='chrome') sur {settings.garmin_store_dashboard_url}\n"
        "[garmin-store] Connectez-vous à votre compte développeur Garmin (2FA/CAPTCHA si requis),\n"
        "[garmin-store] puis appuyez sur Entrée dans cette console une fois le tableau de bord affiché."
    )

    try:
        with sync_playwright() as p:
            browser = _launch_browser(p, headless=False)
            context = browser.new_context(
                storage_state=str(state_file) if state_file.exists() else None
            )
            page = context.new_page()
            page.goto(
                settings.garmin_store_dashboard_url,
                wait_until="domcontentloaded",
                timeout=60000,
            )
            input()
            context.storage_state(path=str(state_file))
            browser.close()
    except Exception as exc:
        return {
            "ok": False,
            "state_file": str(state_file),
            "error": f"Échec de sauvegarde de la session Garmin Store : {exc}",
        }

    return {
        "ok": True,
        "state_file": str(state_file),
        "message": f"Session Garmin Connect IQ Store sauvegardée dans {state_file}",
    }


def _fill_release_notes(page: Any, notes: str) -> int:
    """Fill visible release-notes / What's New textarea(s) and return count filled."""
    filled = 0
    candidate_selectors = [
        'textarea[name*="whatsNew" i]',
        'textarea[name*="release" i]',
        'textarea[name*="note" i]',
        'textarea[id*="whatsNew" i]',
        'textarea[id*="release" i]',
        'textarea[placeholder*="What\'s New" i]',
        'textarea[placeholder*="Nouveaut" i]',
    ]
    seen_elements: set[Any] = set()
    for sel in candidate_selectors:
        try:
            locs = page.locator(sel)
            count = locs.count()
            for idx in range(count):
                el = locs.nth(idx)
                if not el.is_visible(timeout=500):
                    continue
                handle = el.element_handle()
                if handle in seen_elements:
                    continue
                seen_elements.add(handle)
                el.fill(notes)
                filled += 1
        except Exception:
            continue

    if filled == 0:
        # Fallback: fill the first visible empty/short textarea if labeled appropriately
        try:
            label_patterns = re.compile(r"(what'?s\s*new|release\s*notes|nouveaut|notes\s*de\s*version)", re.I)
            labelled = page.get_by_label(label_patterns)
            for idx in range(labelled.count()):
                el = labelled.nth(idx)
                if el.is_visible(timeout=500):
                    el.fill(notes)
                    filled += 1
        except Exception:
            pass

    return filled


def _open_app_and_upload_form(page: Any, app_id: str, dashboard_url: str) -> None:
    """Navigate from the Developer Dashboard to the app's new-version upload form."""
    app_link_locators = [
        page.locator(f'a[href*="{app_id}"]'),
        page.locator(f'[data-app-id="{app_id}"]'),
    ]
    clicked_app = _click_first_visible(page, app_link_locators, timeout_ms=8000)
    if not clicked_app:
        # Direct navigation fallback based on Connect IQ dashboard URL structure
        base = dashboard_url.rstrip("/")
        if "/developer/dashboard" in base:
            candidate_url = f"{base}/apps/{app_id}"
            page.goto(candidate_url, wait_until="domcontentloaded", timeout=30000)
        else:
            raise RuntimeError(
                f"Application introuvable sur le tableau de bord (id={app_id}). "
                "Vérifiez les sélecteurs avec --headful --dry-run-deploy."
            )

    page.wait_for_timeout(1200)

    # If a file input is already present on the page, no extra click is needed
    try:
        if page.locator('input[type="file"]').count() > 0:
            return
    except Exception:
        pass

    upload_trigger_locators = [
        page.get_by_role("button", name=re.compile(r"(upload\s+new\s+version|new\s+version|update|mettre\s+à\s+jour|ajouter\s+une\s+version)", re.I)),
        page.get_by_role("link", name=re.compile(r"(upload\s+new\s+version|new\s+version|update|mettre\s+à\s+jour|ajouter\s+une\s+version)", re.I)),
        page.locator('a[href*="upload"], a[href*="version"], button:has-text("Upload")'),
    ]
    clicked_upload = _click_first_visible(page, upload_trigger_locators, timeout_ms=6000)
    if not clicked_upload:
        raise RuntimeError(
            "Bouton d'ajout/mise à jour de version introuvable sur la fiche Garmin IQ. "
            "Relancez avec --headful --dry-run-deploy pour inspecter la page."
        )
    page.wait_for_timeout(1000)


def _upload_iq_file(page: Any, iq_path: Path) -> None:
    """Attach the `.iq` archive to the upload file input."""
    file_input = page.locator('input[type="file"]').first
    file_input.wait_for(state="attached", timeout=15000)
    file_input.set_input_files(str(iq_path.resolve()))
    page.wait_for_timeout(1500)


def _submit_new_version(page: Any) -> None:
    """Click the final Submit/Publish button on the Garmin IQ upload form."""
    submit_locators = [
        page.get_by_role("button", name=re.compile(r"^(submit|publish|save|soumettre|publier|enregistrer)(\s+.*)?$", re.I)),
        page.locator('button[type="submit"], input[type="submit"]'),
    ]
    if not _click_first_visible(page, submit_locators, timeout_ms=10000):
        raise RuntimeError(
            "Bouton final de soumission (Submit / Publier) introuvable. "
            "Relancez avec --headful --dry-run-deploy pour vérifier le formulaire."
        )
    page.wait_for_timeout(3000)


def deploy_garmin_store(
    settings: Settings,
    iq_path: Path,
    version: str,
    release_notes: str = "",
    headful: bool = False,
    dry_run: bool = False,
    app_id: str | None = None,
) -> dict[str, Any]:
    """Upload and optionally submit a compiled `.iq` package to Garmin Connect IQ Store."""
    resolved_iq = Path(iq_path)
    notes = release_notes.strip() or default_release_notes(version)

    result: dict[str, Any] = {
        "ok": False,
        "version": version,
        "artifact": str(resolved_iq),
        "app_id": app_id,
        "dry_run": dry_run,
        "release_notes": notes,
        "notes_fields_filled": 0,
        "screenshot": None,
        "error": None,
    }

    if not resolved_iq.exists():
        result["error"] = f"Package .iq introuvable : {resolved_iq}"
        return result
    if resolved_iq.suffix.lower() != ".iq":
        result["error"] = f"Le fichier à déployer doit être un .iq (reçu : {resolved_iq.name})."
        return result

    try:
        resolved_app_id = app_id or read_manifest_app_id()
    except Exception as exc:
        result["error"] = f"Impossible de lire l'app ID Garmin : {exc}"
        return result
    result["app_id"] = resolved_app_id

    state_file = settings.garmin_store_state_file
    if not state_file.exists():
        result["error"] = (
            f"Session Garmin Connect IQ Store introuvable ({state_file}). "
            "Exécutez d'abord : run_sync_and_release.bat --login-garmin-store"
        )
        return result

    try:
        from playwright.sync_api import sync_playwright

        with sync_playwright() as p:
            browser = _launch_browser(p, headless=not headful)
            context = browser.new_context(storage_state=str(state_file))
            page = context.new_page()
            try:
                page.goto(
                    settings.garmin_store_dashboard_url,
                    wait_until="domcontentloaded",
                    timeout=45000,
                )
                page.wait_for_timeout(1500)

                if _is_captcha_or_challenge(page):
                    result["screenshot"] = _save_debug_screenshot(page, "garmin_store_captcha")
                    result["error"] = (
                        "Défi anti-bot / CAPTCHA détecté sur apps.garmin.com. "
                        "Connectez-vous manuellement via --login-garmin-store ou uploadez le .iq manuellement."
                    )
                    return result

                if _is_login_redirect(page):
                    result["screenshot"] = _save_debug_screenshot(page, "garmin_store_auth")
                    result["error"] = (
                        "Session Garmin Connect IQ Store expirée. "
                        "Relancez : run_sync_and_release.bat --login-garmin-store"
                    )
                    return result

                _open_app_and_upload_form(page, resolved_app_id, settings.garmin_store_dashboard_url)

                if _is_captcha_or_challenge(page):
                    result["screenshot"] = _save_debug_screenshot(page, "garmin_store_captcha")
                    result["error"] = (
                        "Défi anti-bot / CAPTCHA détecté sur la page d'upload Garmin IQ. "
                        "Uploadez le .iq manuellement ou reconnectez-vous avec --login-garmin-store."
                    )
                    return result

                _upload_iq_file(page, resolved_iq)
                result["notes_fields_filled"] = _fill_release_notes(page, notes)

                if dry_run:
                    result["screenshot"] = _save_debug_screenshot(page, "garmin_store_dry_run")
                    result["ok"] = True
                    return result

                _submit_new_version(page)

                if _is_captcha_or_challenge(page):
                    result["screenshot"] = _save_debug_screenshot(page, "garmin_store_captcha")
                    result["error"] = (
                        "Défi anti-bot / CAPTCHA détecté après la soumission. "
                        "Vérifiez le statut manuellement sur apps.garmin.com."
                    )
                    return result

                result["screenshot"] = _save_debug_screenshot(page, "garmin_store_submitted")
                context.storage_state(path=str(state_file))
                result["ok"] = True
                return result
            except Exception as exc:
                result["screenshot"] = _save_debug_screenshot(page, "garmin_store_error")
                result["error"] = f"Erreur Playwright Garmin Store : {exc}"
                return result
            finally:
                browser.close()
    except Exception as exc:
        result["error"] = f"Impossible de lancer Playwright pour Garmin Store : {exc}"
        return result
