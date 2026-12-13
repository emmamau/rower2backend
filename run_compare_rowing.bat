@echo off
setlocal
chcp 65001 >nul
set PYTHONUTF8=1

cd /d "%~dp0"

set "VENV_PY=%~dp0.venv-analysis\Scripts\python.exe"
if not exist "%VENV_PY%" (
    echo [ERREUR] Environnement virtuel introuvable : "%VENV_PY%"
    echo Creez-le avec : uv venv .venv-analysis --python 3.12 ^&^& uv pip install --python .venv-analysis\Scripts\python.exe pandas numpy scipy fitparse
    pause
    exit /b 1
)

"%VENV_PY%" "%~dp0compare_rowing.py" %*
set "EXIT_CODE=%ERRORLEVEL%"

echo %cmdcmdline% | find /i "%~0" >nul
if not errorlevel 1 (
    echo.
    pause
)

exit /b %EXIT_CODE%
