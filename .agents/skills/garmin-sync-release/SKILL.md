---
name: garmin-sync-release
description: >-
  Orchestrates the full Garmin Connect IQ release cycle in this repository:
  fetches the latest Garmin (.fit) and SmartRow (.csv) rowing workouts,
  verifies the matching session pair, runs calibration/comparison
  (compare_rowing.py --apply), bumps the manifest version, builds the .iq
  package, and deploys it to the Garmin Connect IQ Store via Playwright.
  Trigger when the user asks to run the full Garmin sync/compare/build/deploy
  pipeline, release a new Garmin app version, recalibrate from the latest
  rowing session, or troubleshoot a Garmin Store deployment.
---

# Garmin Sync, Compare, Build & Store Release

Use this skill to run the end-to-end pipeline via `run_sync_and_release.bat`
(which executes `tools/sync_and_release.py` inside `.venv-analysis`).

## Prerequisites

The pipeline relies on three persisted local sessions (do not commit them):
- Garmin Connect workouts: `tokens/garmin/` (renew with `.\run_fetch_workouts.bat --login-garmin`)
- WaterRower SmartRow: `tokens/smartrow_state.json` (renew with `.\run_fetch_workouts.bat --login-smartrow`)
- Garmin Connect IQ Store: `tokens/garmin_store_state.json` (renew with `.\run_sync_and_release.bat --login-garmin-store`)

Override defaults in `.env` if needed (`GARMIN_STORE_DASHBOARD_URL`, `GARMIN_STORE_STATE_FILE`).

## Execution Workflow

1. **Choose the right flags** based on the user's request:
   - Full cycle (fetch -> pair -> compare `--apply` -> bump/build `.iq` -> deploy Store):
     ```powershell
     .\run_sync_and_release.bat --json
     ```
   - Safe test before publishing (uploads `.iq` and fills notes without submitting):
     ```powershell
     .\run_sync_and_release.bat --json --headful --dry-run-deploy
     ```
   - Build only (skip Store upload):
     ```powershell
     .\run_sync_and_release.bat --json --no-deploy
     ```
   - Custom release notes / version / device:
     - `--release-notes "Texte personnalisé"`
     - `--version 1.5.12`
     - `--device fenix7` (builds `.prg` only; Store deploy is automatically skipped)
     - `--no-apply` (compare without editing `WristRowerEstimator.mc`)
     - `--no-build` (skip build and Store deploy)
     - `--limit 5` (fetch more recent sessions if pairing needs a wider window)

2. **Parse and summarize the JSON result** returned on stdout:
   - `fetch`: status and downloaded/skipped workouts for Garmin and SmartRow.
   - `pair`: matched session filenames, start delta (`start_diff_s`), and overlap (`overlap_s`).
   - `compare`: highlights (e.g., global cost before/after), `--apply` status, and report paths in `resultat/`.
   - `build`: target version, device (`all` or specific), and `.iq`/`.prg` artifact path.
   - `deploy`: Store upload status, `dry_run` flag, number of release-notes fields filled, and debug screenshot path.

3. **Handle errors cleanly**:
   - **Expired Garmin/SmartRow workout session**: report which source failed and give the exact `--login-garmin` or `--login-smartrow` command.
   - **No matching pair**: suggest re-running with a higher `--limit` or checking that both sessions were recorded and synced.
   - **Build failure**: summarize the tail of `build.error` and inspect `garmin/build-store.ps1` output.
   - **Store deployment failure (`deploy.ok == false`)**:
     - Remind the user that the `.iq` artifact is already built and preserved at `build.artifact`.
     - If `deploy.screenshot` is present, inspect it with `read_file` to diagnose login redirects, missing selectors, or UI changes on `apps.garmin.com`.
     - If session expired, instruct the user to run `.\run_sync_and_release.bat --login-garmin-store`.
     - **Never** attempt to bypass a CAPTCHA or anti-bot challenge; report it and ask the user to complete login or upload manually.

4. **Confirm outcome**:
   Present a concise status summary covering all 5 steps, the version/artifact produced, whether the Store submission was real or dry-run, and any follow-up action required.
