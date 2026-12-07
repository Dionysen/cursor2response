#Requires -Version 5.1
<#
.SYNOPSIS
  One-command start/stop for cursor2response (source mode, no Docker).

.EXAMPLE
  .\c2r.ps1 start
  .\c2r.ps1 stop
  .\c2r.ps1 restart
  .\c2r.ps1 status
  .\c2r.ps1 models
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet("start", "stop", "restart", "status", "models", "help")]
    [string]$Command = "help",

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

$ErrorActionPreference = "Stop"
$RepoRoot = $PSScriptRoot
Set-Location $RepoRoot

function Write-Info([string]$Message) {
    Write-Host "[c2r] $Message" -ForegroundColor Cyan
}

function Write-Err([string]$Message) {
    Write-Host "[c2r] $Message" -ForegroundColor Red
}

function Ensure-Node {
    $node = Get-Command node -ErrorAction SilentlyContinue
    if (-not $node) {
        throw "Node.js not found. Install Node.js 24+ and retry."
    }
    $version = (& node -v).TrimStart("v")
    $major = [int]($version.Split(".")[0])
    if ($major -lt 24) {
        throw "Node.js >= 24 required (found v$version)."
    }
}

function Ensure-EnvFile {
    $envPath = Join-Path $RepoRoot ".env"
    $examplePath = Join-Path $RepoRoot ".env.example"
    if (-not (Test-Path $envPath)) {
        if (-not (Test-Path $examplePath)) {
            throw ".env.example missing; cannot bootstrap .env."
        }
        Copy-Item $examplePath $envPath
        Write-Info "Created .env from .env.example"
    }

    $lines = Get-Content $envPath
    $tokenLine = $lines | Where-Object { $_ -match "^CURSOR_SDK_BRIDGE_TOKEN=" } | Select-Object -First 1
    $tokenValue = if ($tokenLine) { ($tokenLine -split "=", 2)[1].Trim() } else { "" }
    if ([string]::IsNullOrWhiteSpace($tokenValue)) {
        $bytes = New-Object byte[] 32
        [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
        $token = -join ($bytes | ForEach-Object { $_.ToString("x2") })
        $updated = $false
        $lines = $lines | ForEach-Object {
            if ($_ -match "^CURSOR_SDK_BRIDGE_TOKEN=") {
                $updated = $true
                "CURSOR_SDK_BRIDGE_TOKEN=$token"
            }
            else {
                $_
            }
        }
        if (-not $updated) {
            $lines += "CURSOR_SDK_BRIDGE_TOKEN=$token"
        }
        $lines | Set-Content $envPath -Encoding utf8
        Write-Info "Generated CURSOR_SDK_BRIDGE_TOKEN in .env"
    }
}

function Ensure-Build {
    $sidecar = Join-Path $RepoRoot "dist\runtime\sidecar\server.js"
    $nodeModules = Join-Path $RepoRoot "node_modules"
    if (-not (Test-Path $nodeModules)) {
        Write-Info "Installing dependencies (npm ci)..."
        & npm ci
        if ($LASTEXITCODE -ne 0) { throw "npm ci failed" }
    }
    if (-not (Test-Path $sidecar)) {
        Write-Info "Building server (npm run build)..."
        & npm run build
        if ($LASTEXITCODE -ne 0) { throw "npm run build failed" }
    }
}

function Invoke-Server {
    param([string[]]$ServerArgs)
    & node (Join-Path $RepoRoot "server.mjs") @ServerArgs | Out-Host
    return $LASTEXITCODE
}

function Show-Help {
    @"
cursor2response local control

Usage:
  .\c2r.ps1 start [--port PORT] [--foreground]
  .\c2r.ps1 stop
  .\c2r.ps1 restart
  .\c2r.ps1 status
  .\c2r.ps1 models [--json]

Or via cmd wrapper:
  .\c2r.cmd start
  .\c2r.cmd stop

API base URL after start: http://127.0.0.1:6718/v1
"@ | Write-Host
}

try {
    switch ($Command) {
        "help" {
            Show-Help
            exit 0
        }
        "start" {
            Ensure-Node
            Ensure-EnvFile
            Ensure-Build
            Write-Info "Starting..."
            $code = Invoke-Server (@("start") + $Rest)
            exit $code
        }
        "stop" {
            Ensure-Node
            Write-Info "Stopping..."
            $code = Invoke-Server @("stop")
            exit $code
        }
        "restart" {
            Ensure-Node
            Ensure-EnvFile
            Ensure-Build
            Write-Info "Stopping (if running)..."
            [void](Invoke-Server @("stop"))
            Write-Info "Starting..."
            $code = Invoke-Server (@("start") + $Rest)
            exit $code
        }
        "status" {
            Ensure-Node
            $code = Invoke-Server @("status")
            exit $code
        }
        "models" {
            Ensure-Node
            $code = Invoke-Server (@("models") + $Rest)
            exit $code
        }
    }
}
catch {
    Write-Err $_.Exception.Message
    exit 1
}
