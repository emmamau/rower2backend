@echo off
setlocal EnableExtensions
chcp 65001 >nul
set PYTHONUTF8=1

cd /d "%~dp0"

set "VENV_PY=%~dp0.venv-analysis\Scripts\python.exe"
if not exist "%VENV_PY%" (
    echo [ERREUR] Environnement virtuel introuvable : "%VENV_PY%"
    echo Verifie que .venv-analysis est bien cree et que requirements.txt y est installe.
    goto :finish
)

"%VENV_PY%" "%~dp0tools\fetch_workouts.py" %*
set "EXIT_CODE=%ERRORLEVEL%"

:finish
if not defined EXIT_CODE set "EXIT_CODE=1"
echo %cmdcmdline% | find /i "%~0" >nul
if not errorlevel 1 (
    echo.
    pause
)

exit /b %EXIT_CODE%
