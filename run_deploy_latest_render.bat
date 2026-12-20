@echo off
setlocal EnableExtensions
chcp 65001 >nul
set PYTHONUTF8=1

cd /d "%~dp0"

set "VENV_PY=%~dp0.venv-analysis\Scripts\python.exe"
if not exist "%VENV_PY%" (
    echo [ERREUR] Environnement virtuel introuvable : "%VENV_PY%"
    exit /b 1
)

REM Deploie le dernier commit (API puis frontEnd) sur Render.com
REM Sortie compacte UTF-8 sur stdout adaptee a un prompt Telegram.
"%VENV_PY%" "%~dp0tools\deploy_render.py" --no-push --allow-dirty %*
exit /b %ERRORLEVEL%
