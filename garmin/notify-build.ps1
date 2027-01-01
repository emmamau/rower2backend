# Sends a Telegram message about a Garmin build. Never fails the caller and never
# prints the token. Keep this file ASCII: Windows PowerShell reads it as ANSI.
#
# Configuration, first match wins:
#   1. environment or repo .env: TELEGRAM_BOT_TOKEN + TELEGRAM_CHAT_ID
#   2. environment or repo .env: SIMULATOR_TELEGRAM_BOT_TOKEN + SIMULATOR_TELEGRAM_ALLOWED_CHAT_IDS
#   3. the simulator saved settings (virtual_watches.json)
param(
    [Parameter(Mandatory = $true)]
    [string]$Message
)

try {
    $root = Split-Path $PSScriptRoot -Parent

    $dotenv = @{}
    $dotenvPath = Join-Path $root ".env"
    if (Test-Path $dotenvPath) {
        foreach ($line in Get-Content -Path $dotenvPath) {
            if ($line -match '^\s*([A-Za-z_]\w*)\s*=\s*(.*?)\s*$') {
                $dotenv[$Matches[1]] = $Matches[2].Trim('"', "'")
            }
        }
    }
    function Get-Setting($Name) {
        $value = [Environment]::GetEnvironmentVariable($Name)
        if ([string]::IsNullOrWhiteSpace($value)) { $value = $dotenv[$Name] }
        return $value
    }

    $token = ""
    $chats = ""
    foreach ($pair in @(
            @("TELEGRAM_BOT_TOKEN", "TELEGRAM_CHAT_ID"),
            @("SIMULATOR_TELEGRAM_BOT_TOKEN", "SIMULATOR_TELEGRAM_ALLOWED_CHAT_IDS"))) {
        $t = Get-Setting $pair[0]
        $c = Get-Setting $pair[1]
        if ($t -and $c) { $token = $t; $chats = $c; break }
    }

    if (-not $token) {
        # The simulator writes relative to its working directory: take the newest file.
        $saved = @("simulator\virtual_watches.json", "simulator\simulator\virtual_watches.json") |
            ForEach-Object { Join-Path $root $_ } |
            Where-Object { Test-Path $_ } |
            Get-Item | Sort-Object LastWriteTime -Descending
        foreach ($file in $saved) {
            $config = Get-Content -Path $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($config.telegram_bot_token -and $config.telegram_allowed_chat_ids) {
                $token = $config.telegram_bot_token
                $chats = $config.telegram_allowed_chat_ids
                break
            }
        }
    }

    if (-not $token) {
        Write-Host "[notify-build] No Telegram token + chat id found, nothing sent."
        return
    }

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    foreach ($chat in ($chats -split '[\s,;]+' | Where-Object { $_ })) {
        $body = @{ chat_id = $chat; text = $Message } | ConvertTo-Json
        Invoke-RestMethod -Method Post -TimeoutSec 15 `
            -Uri "https://api.telegram.org/bot$token/sendMessage" `
            -ContentType "application/json; charset=utf-8" `
            -Body ([System.Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
        Write-Host "[notify-build] Telegram message sent."
    }
} catch {
    # The exception type only: a request error may carry the URL, which holds the token.
    $status = if ($_.Exception.Response) { "HTTP $([int]$_.Exception.Response.StatusCode)" } else { "$($_.Exception.Status)" }
    Write-Host "[notify-build] Telegram notification failed ($($_.Exception.GetType().Name) $status)."
}
