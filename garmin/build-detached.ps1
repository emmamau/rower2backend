# Starts the PROD Store packaging in its own process, so it survives the terminal
# (or agent session) that launched it. Progress: garmin\bin\build-store.log
$root = Split-Path $PSScriptRoot -Parent
Start-Process powershell -WindowStyle Hidden -WorkingDirectory $root `
    -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', '.\garmin\build-store.ps1', '-Env', 'prod', '-AllowUntaggedProd' `
    -RedirectStandardOutput "$root\garmin\bin\build-store.log" `
    -RedirectStandardError "$root\garmin\bin\build-store.err.log"
