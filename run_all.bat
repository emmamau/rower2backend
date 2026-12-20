@echo off
setlocal EnableExtensions
chcp 65001 >nul
set PYTHONUTF8=1

cd /d "%~dp0"

echo [1/1] Recuperation Garmin + SmartRow, copie dans data\ et lancement de run_compare_rowing.bat...
echo.
call "%~dp0run_fetch_workouts.bat" --run-compare %*
set "EXIT_CODE=%ERRORLEVEL%"

echo.
if "%EXIT_CODE%"=="0" (
    echo [OK] Tout s'est termine avec succes.
) else (
    echo [ERREUR] Le traitement s'est termine avec le code %EXIT_CODE%.
    echo Si une session a expire, relance :
    echo   run_fetch_workouts.bat --login-garmin
    echo   run_fetch_workouts.bat --login-smartrow
)

echo %cmdcmdline% | find /i "%~0" >nul
if not errorlevel 1 (
    echo.
    pause
)

exit /b %EXIT_CODE%
