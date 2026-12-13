@echo off
setlocal EnableExtensions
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

set "HAS_JSON_OUT=0"
set "IS_HELP=0"
for %%A in (%*) do (
    if /i "%%~A"=="--json-out" set "HAS_JSON_OUT=1"
    if /i "%%~A"=="-h" set "IS_HELP=1"
    if /i "%%~A"=="--help" set "IS_HELP=1"
)

if "%IS_HELP%"=="1" goto :run_help

set "OUT_DIR=%~dp0resultat"
if not exist "%OUT_DIR%" mkdir "%OUT_DIR%"

for /f "usebackq delims=" %%I in (`powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HH-mm-ss"`) do set "TIMESTAMP=%%I"
set "TXT_OUT=%OUT_DIR%\resultat_%TIMESTAMP%.txt"
set "JSON_OUT=%OUT_DIR%\resultat_%TIMESTAMP%.json"

if "%HAS_JSON_OUT%"=="1" goto :run_custom_json

"%VENV_PY%" "%~dp0compare_rowing.py" --json-out "%JSON_OUT%" %* > "%TXT_OUT%" 2>&1
set "EXIT_CODE=%ERRORLEVEL%"
goto :after_run

:run_custom_json
"%VENV_PY%" "%~dp0compare_rowing.py" %* > "%TXT_OUT%" 2>&1
set "EXIT_CODE=%ERRORLEVEL%"
goto :after_run

:run_help
"%VENV_PY%" "%~dp0compare_rowing.py" %*
set "EXIT_CODE=%ERRORLEVEL%"
goto :finish

:after_run
if exist "%TXT_OUT%" type "%TXT_OUT%"
if not "%EXIT_CODE%"=="0" (
    if exist "%TXT_OUT%" del /q "%TXT_OUT%"
    goto :finish
)
echo Rapport texte enregistre vers : %TXT_OUT%

:finish
echo %cmdcmdline% | find /i "%~0" >nul
if not errorlevel 1 (
    echo.
    pause
)

exit /b %EXIT_CODE%
