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

"%VENV_PY%" "%~dp0tools\sync_and_release.py" %*
exit /b %ERRORLEVEL%
