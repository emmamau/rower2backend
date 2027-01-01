<#
.SYNOPSIS
    Compile and package the Garmin Connect IQ RowerApp for the Connect IQ Store.

.DESCRIPTION
    Builds a release .iq package (all devices in manifest.xml) or a single-device .prg
    using the installed Connect IQ SDK and developer_key.der.

.EXAMPLE
    .\garmin\build-store.ps1
    Packages RowerApp-<version>.iq and RowerApp.iq in garmin\bin\.

.EXAMPLE
    .\garmin\build-store.ps1 -Env prod -Version 1.3.1 -RunTests
    Verifies main + version tag (vX.Y.Z or X.Y.Z), bumps manifest.xml to 1.3.1, runs fenix7 unit tests, then builds the .iq package.

.EXAMPLE
    .\garmin\build-store.ps1 -Env dev -Device fenix7
    Builds a release .prg for fenix7 targeting the DEV API (sideload / simulator test).
#>
[CmdletBinding()]
param(
    [ValidateSet("dev", "prod")]
    [string]$Env = "dev",
    [string]$Version = "",
    [string]$Device = "",
    [switch]$RunTests,
    [switch]$AllowUntaggedProd,
    [switch]$Force,
    [int]$Optimization = 2,
    [string]$SdkBin = "",
    [string]$KeyPath = ""
)

$ErrorActionPreference = "Stop"

$GarminDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $GarminDir
$JunglePath = Join-Path $GarminDir "monkey.jungle"
$ManifestPath = Join-Path $GarminDir "manifest.xml"
$BinDir = Join-Path $GarminDir "bin"

if ([string]::IsNullOrWhiteSpace($KeyPath)) {
    $KeyPath = Join-Path $RepoRoot "developer_key.der"
}

if (-not (Test-Path $JunglePath)) {
    throw "monkey.jungle not found at $JunglePath"
}
if (-not (Test-Path $ManifestPath)) {
    throw "manifest.xml not found at $ManifestPath"
}
if (-not (Test-Path $KeyPath)) {
    throw "Developer key not found at $KeyPath"
}

# Locate Connect IQ SDK bin directory
if ([string]::IsNullOrWhiteSpace($SdkBin)) {
    $SdksRoot = Join-Path $env:APPDATA "Garmin\ConnectIQ\Sdks"
    if (-not (Test-Path $SdksRoot)) {
        throw "Connect IQ SDK directory not found at $SdksRoot. Pass -SdkBin explicitly."
    }
    $LatestSdk = Get-ChildItem -Path $SdksRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1
    if (-not $LatestSdk) {
        throw "No Connect IQ SDK found inside $SdksRoot. Pass -SdkBin explicitly."
    }
    $SdkBin = Join-Path $LatestSdk.FullName "bin"
}

$MonkeyC = Join-Path $SdkBin "monkeyc.bat"
$MonkeyDo = Join-Path $SdkBin "monkeydo.bat"
$SimulatorExe = Join-Path $SdkBin "simulator.exe"

if (-not (Test-Path $MonkeyC)) {
    throw "monkeyc.bat not found at $MonkeyC"
}

# One build at a time: concurrent builds would share garmin\bin and AppEnvConfig.mc.
# Windows releases the handle when the process ends, so a killed build leaves no stale lock.
if (-not (Test-Path $BinDir)) {
    New-Item -ItemType Directory -Path $BinDir | Out-Null
}
try {
    $BuildLock = [System.IO.File]::Open((Join-Path $BinDir ".build-store.lock"), "OpenOrCreate", "ReadWrite", "None")
} catch {
    throw "REFUSED: another build-store.ps1 build is already running."
}

# Read or update version in manifest.xml
[xml]$ManifestXml = Get-Content -Path $ManifestPath -Raw -Encoding UTF8
$AppNode = $ManifestXml.manifest.application
if (-not $AppNode) {
    throw "Could not find <iq:application> in $ManifestPath"
}

if (-not [string]::IsNullOrWhiteSpace($Version)) {
    $RawContent = Get-Content -Path $ManifestPath -Raw -Encoding UTF8
    $UpdatedContent = [regex]::Replace(
        $RawContent,
        '(<iq:application\b[^>]*\bversion=")[^"]*(")',
        ('${1}' + $Version + '${2}'),
        1
    )
    [System.IO.File]::WriteAllText($ManifestPath, $UpdatedContent, (New-Object System.Text.UTF8Encoding $false))
    $AppVersion = $Version
    Write-Host "[build-store] Updated manifest.xml version -> $AppVersion" -ForegroundColor Cyan

    $StringsPaths = @(
        (Join-Path $GarminDir "resources\strings\strings.xml"),
        (Join-Path $GarminDir "resources-fre\strings\strings.xml"),
        (Join-Path $GarminDir "resources-deu\strings\strings.xml"),
        (Join-Path $GarminDir "resources-dut\strings\strings.xml"),
        (Join-Path $GarminDir "resources-ita\strings\strings.xml"),
        (Join-Path $GarminDir "resources-por\strings\strings.xml"),
        (Join-Path $GarminDir "resources-spa\strings\strings.xml")
    )
    foreach ($StringsPath in $StringsPaths) {
        if (Test-Path $StringsPath) {
            $StringsRaw = Get-Content -Path $StringsPath -Raw -Encoding UTF8
            $StringsUpdated = [regex]::Replace(
                $StringsRaw,
                '(<string\s+id="AppVersion">)[^<]*(</string>)',
                ('${1}' + $Version + '${2}'),
                1
            )
            [System.IO.File]::WriteAllText($StringsPath, $StringsUpdated, (New-Object System.Text.UTF8Encoding $false))
            Write-Host "[build-store] Updated $StringsPath AppVersion -> $AppVersion" -ForegroundColor Cyan
        }
    }
} else {
    $AppVersion = $AppNode.version
}

# Environment isolation guard: DEV builds NEVER package a Store .iq bundle
$IsStorePackage = [string]::IsNullOrWhiteSpace($Device)
if ($Env -eq "dev" -and $IsStorePackage) {
    throw "REFUSED: Cannot package a Connect IQ Store .iq bundle with -Env dev. Pass -Device <model> (e.g. -Device fenix7) for local .prg sideload, or use -Env prod on main with a version tag (X.Y.Z or vX.Y.Z)."
}

# PROD Store package guard: require HEAD to be on main and tagged X.Y.Z or vX.Y.Z
if ($Env -eq "prod" -and $IsStorePackage -and -not $AllowUntaggedProd) {
    $CurrentBranch = (& git -C $RepoRoot rev-parse --abbrev-ref HEAD 2>$null).Trim()
    $ExactTag = (& git -C $RepoRoot describe --tags --exact-match --match "v[0-9]*.[0-9]*.[0-9]*" --match "[0-9]*.[0-9]*.[0-9]*" HEAD 2>$null)
    if ($ExactTag) { $ExactTag = $ExactTag.Trim() }
    if ($ExactTag -and $ExactTag -notmatch '^v?\d+\.\d+\.\d+$') { $ExactTag = "" }
    & git -C $RepoRoot merge-base --is-ancestor HEAD main 2>$null
    $IsOnMain = ($LASTEXITCODE -eq 0)
    if (-not $IsOnMain -or [string]::IsNullOrWhiteSpace($ExactTag)) {
        throw "REFUSED: PROD .iq packaging requires a commit on 'main' with an exact tag 'X.Y.Z' or 'vX.Y.Z' (current branch='$CurrentBranch', tag='$ExactTag', onMain=$IsOnMain). Pass -AllowUntaggedProd only for explicit local dry-runs."
    }
    Write-Host "[build-store] PROD release guard OK: tag $ExactTag on main" -ForegroundColor Green
}

# Write garmin/source/AppEnvConfig.mc for the selected environment
$TargetApiUrl = if ($Env -eq "prod") {
    "https://rower-api-service.onrender.com"
} else {
    "https://rowerrace-api-dev.onrender.com"
}
$AppEnvConfigPath = Join-Path $GarminDir "source\AppEnvConfig.mc"
$AppEnvConfigContent = @"
import Toybox.Lang;

// Auto-generated / switched by garmin/build-store.ps1 (-Env dev|prod).
// Defaults strictly to DEV so unconfigured builds never hit production.
module AppEnvConfig {
    function getEnv() as String {
        return "$Env";
    }

    function getBaseUrl() as String {
        return "$TargetApiUrl";
    }
}
"@
[System.IO.File]::WriteAllText($AppEnvConfigPath, $AppEnvConfigContent, (New-Object System.Text.UTF8Encoding $false))
Write-Host "[build-store] Environment: $Env -> $TargetApiUrl" -ForegroundColor Cyan

Write-Host "[build-store] SDK: $SdkBin" -ForegroundColor Gray
Write-Host "[build-store] App version: $AppVersion" -ForegroundColor Cyan

# Optional unit tests on fenix7 before packaging
if ($RunTests) {
    $TestDevice = if ([string]::IsNullOrWhiteSpace($Device)) { "fenix7" } else { $Device }
    $TestPrg = Join-Path $BinDir "rower_test.prg"
    Write-Host "[build-store] Building unit tests ($TestDevice)..." -ForegroundColor Yellow
    & $MonkeyC -f $JunglePath -o $TestPrg -y $KeyPath -t -d $TestDevice -w
    if ($LASTEXITCODE -ne 0) {
        throw "Unit test build failed with exit code $LASTEXITCODE"
    }

    if (-not (Get-Process -Name "simulator" -ErrorAction SilentlyContinue)) {
        if (Test-Path $SimulatorExe) {
            Write-Host "[build-store] Starting Connect IQ simulator..." -ForegroundColor Gray
            Start-Process -FilePath $SimulatorExe | Out-Null
            Start-Sleep -Seconds 3
        }
    }

    Write-Host "[build-store] Running unit tests ($TestDevice)..." -ForegroundColor Yellow
    & $MonkeyDo $TestPrg $TestDevice /t
    if ($LASTEXITCODE -ne 0) {
        throw "Unit tests failed with exit code $LASTEXITCODE"
    }
}

# Build single-device .prg OR full Store .iq package
if (-not [string]::IsNullOrWhiteSpace($Device)) {
    $OutPrg = Join-Path $BinDir "RowerApp_${Device}.prg"
    Write-Host "[build-store] Compiling release .prg for $Device..." -ForegroundColor Yellow
    & $MonkeyC -f $JunglePath -o $OutPrg -y $KeyPath -r -O $Optimization -d $Device -w
    if ($LASTEXITCODE -ne 0) {
        throw "Compilation failed for device $Device (exit code $LASTEXITCODE)"
    }
    $SizeKB = [math]::Round((Get-Item $OutPrg).Length / 1KB, 1)
    Write-Host "[build-store] SUCCESS: $OutPrg ($SizeKB KB)" -ForegroundColor Green
} else {
    $VersionedIq = Join-Path $BinDir "RowerApp-${AppVersion}.iq"
    $LatestIq = Join-Path $BinDir "RowerApp.iq"

    # Fingerprint of everything that goes into the package: a finished .iq is only
    # reused when none of it changed since that version was built.
    $Inputs = @($ManifestPath, $JunglePath, $KeyPath)
    $InputDirs = Get-ChildItem -Path $GarminDir -Directory |
        Where-Object { $_.Name -eq "source" -or $_.Name -like "resources*" }
    $Inputs += $InputDirs | ForEach-Object { Get-ChildItem -Path $_.FullName -Recurse -File } |
        ForEach-Object { $_.FullName }
    $Lines = @("sdk=$SdkBin", "optimization=$Optimization")
    $Lines += $Inputs | Sort-Object | ForEach-Object { "$_=$((Get-FileHash -LiteralPath $_).Hash)" }
    $Sha = [System.Security.Cryptography.SHA256]::Create()
    $Fingerprint = [System.BitConverter]::ToString(
        $Sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Lines -join "`n")))
    $FingerprintPath = "$VersionedIq.fingerprint"

    $AlreadyBuilt = -not $Force -and (Test-Path $VersionedIq) -and (Test-Path $FingerprintPath) -and
        ((Get-Content -Path $FingerprintPath -Raw).Trim() -eq $Fingerprint)

    if (-not $AlreadyBuilt) {
        # Build aside, so an interrupted build never leaves a truncated .iq behind
        $PartialDir = Join-Path $BinDir ".partial"
        New-Item -ItemType Directory -Path $PartialDir -Force | Out-Null
        $PartialIq = Join-Path $PartialDir "RowerApp-${AppVersion}.iq"
        Write-Host "[build-store] Packaging Connect IQ Store bundle (.iq)..." -ForegroundColor Yellow
        & $MonkeyC -e -f $JunglePath -o $PartialIq -y $KeyPath -r -O $Optimization -w
        if ($LASTEXITCODE -ne 0) {
            $PackagingExitCode = $LASTEXITCODE
            & (Join-Path $GarminDir "notify-build.ps1") -Message "Garmin $AppVersion : echec du packaging .iq (code $PackagingExitCode)."
            throw "Store packaging failed (exit code $PackagingExitCode)"
        }
        Move-Item -Path $PartialIq -Destination $VersionedIq -Force
        Set-Content -Path $FingerprintPath -Value $Fingerprint -Encoding ASCII
    }

    Copy-Item -Path $VersionedIq -Destination $LatestIq -Force
    $SizeMB = [math]::Round((Get-Item $VersionedIq).Length / 1MB, 2)
    if ($AlreadyBuilt) {
        Write-Host "[build-store] $AppVersion already packaged from the same sources (use -Force to rebuild)." -ForegroundColor Cyan
    }
    Write-Host "[build-store] SUCCESS: $VersionedIq ($SizeMB MB)" -ForegroundColor Green
    Write-Host "[build-store] Copied to: $LatestIq" -ForegroundColor Green
    & (Join-Path $GarminDir "notify-build.ps1") -Message "Garmin $AppVersion : fichier .iq disponible ($SizeMB MB)`ngarmin\bin\RowerApp-${AppVersion}.iq"
}
