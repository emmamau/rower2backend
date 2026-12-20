---
name: render-deploy
description: >-
  Orchestrates GitHub push and Render.com deployment for the Node.js API
  (rower-api-service) and Angular web frontend (rower-dashboard-frontend):
  validates Git branch and clean working tree, runs local build/tests,
  pushes to origin, detects or triggers Render deploys sequentially (API
  first, then frontend), polls until live, surfaces failure logs, and
  verifies public health checks. Trigger when the user asks to deploy the
  API or frontend to Render, push and release a new web/backend version,
  or check Render deployment status.
---

# Render API & Frontend Deployment

Use this skill to run the deployment pipeline via `run_deploy_render.bat`
(which executes `tools/deploy_render.py` inside `.venv-analysis`).

## Prerequisites

Configure `.env` (see `.env.example`; never commit `.env`):
- `RENDER_API_KEY`: required Render REST API key.
- `RENDER_API_SERVICE_ID` / `RENDER_FRONTEND_SERVICE_ID`: optional (resolved automatically by name from `render.yaml`: `rower-api-service`, `rower-dashboard-frontend`).
- `RENDER_API_URL`: optional (defaults to `https://rower-api-service.onrender.com`).
- `RENDER_FRONTEND_URL`: optional (resolved automatically from Render API if unset).
- `RENDER_BRANCH`: optional (defaults to `main`).

## Execution Workflow

1. **Choose the right flags** based on the user's request:
   - Full sequential deploy (checks -> push `main` -> API -> health -> frontend -> health):
     ```powershell
     .\run_deploy_render.bat --json
     ```
   - Latest commit deploy (no git push, compact Telegram summary on stdout):
     ```powershell
     .\run_deploy_latest_render.bat
     ```
   - Safe validation without pushing or triggering Render:
     ```powershell
     .\run_deploy_render.bat --json --dry-run
     ```
   - Read-only status + live health check:
     ```powershell
     .\run_deploy_render.bat --json --status
     ```
   - Single target / parallel / options:
     - `--only api` or `--only frontend`
     - `--parallel` (deploy API and frontend simultaneously)
     - `--branch <name>` (override `RENDER_BRANCH` / `main`)
     - `--skip-tests` / `--skip-build`
     - `--no-push` (deploy current remote commit on Render)
     - `--clear-cache` (clear Render build cache on manual deploy)
     - `--version X.Y.Z` (optional semver update in `package.json`; stops so you commit it first)

2. **Parse and summarize the JSON result** returned on stdout (progress logs go to stderr):
   - `git`: branch, commit SHA, clean status.
   - `checks`: build/test outcome per target.
   - `push`: push status (or why it was skipped).
   - `deploy.api` / `deploy.frontend`: `deploy_id`, `status`, `reused_auto_deploy` vs `triggered`, and `logs_tail` if failed.
   - `health.api` / `health.frontend`: HTTP status and `/health` JSON payload.

3. **Handle errors cleanly**:
   - **Wrong branch or dirty working tree**: report the exact branch/files and do **not** auto-commit or force-push; ask the user how to proceed.
   - **Missing `RENDER_API_KEY`**: ask the user to add it to `.env` (never ask them to paste secrets in chat).
   - **Local build/test failure**: summarize the tail of `checks.targets.<target>.steps[].error`.
   - **Render deploy failure**: report `deploy_id`, final `status`, and summarize `logs_tail`. Note that in sequential mode, if `api` fails, `frontend` is intentionally not deployed.
   - **Health check failure**: report the URL, HTTP status, and error (note: Render free tier may take longer to cold-start).

4. **Confirm outcome**:
   Present a concise status summary covering Git commit/branch, local checks, GitHub push, both Render deploys (reused auto-deploy vs manual trigger), and live health checks.
