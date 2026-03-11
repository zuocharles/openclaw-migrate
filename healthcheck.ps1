# OpenClaw Post-Migration Health Check for Windows
# Run in PowerShell on the TARGET Windows machine after migration
# Usage: .\healthcheck.ps1

$OpenClawDir = "$env:USERPROFILE\.openclaw"
$ConfigFile = "$OpenClawDir\openclaw.json"
$ReportFile = "healthcheck-report.txt"
$Pass = 0; $Warn = 0; $Fail = 0

function Write-Report { param($msg) $msg | Tee-Object -FilePath $ReportFile -Append }
function Pass-Check { param($msg) Write-Report "  [PASS] $msg"; $script:Pass++ }
function Warn-Check { param($msg) Write-Report "  [WARN] $msg"; $script:Warn++ }
function Fail-Check { param($msg) Write-Report "  [FAIL] $msg"; $script:Fail++ }
function Write-Head { param($msg) Write-Report "`n$msg"; Write-Report ("-" * 50) }

"" | Set-Content $ReportFile
Write-Report "OpenClaw Post-Migration Health Check (Windows)"
Write-Report "Generated: $(Get-Date)"
Write-Report "Machine: $env:COMPUTERNAME"
Write-Report ("=" * 50)

# ─── 1. OpenClaw installation ────────────────────────────────────────────────
Write-Head "1. OpenClaw Installation"

$ocVersion = openclaw --version 2>&1
if ($LASTEXITCODE -eq 0) {
    Pass-Check "openclaw installed: $ocVersion"
} else {
    Fail-Check "openclaw not found — run: iwr -useb https://openclaw.ai/install.ps1 | iex"
}

if (Test-Path $OpenClawDir) {
    Pass-Check ".openclaw directory exists at $OpenClawDir"
} else {
    Fail-Check ".openclaw not found at $OpenClawDir"
}

# ─── 2. Config file ──────────────────────────────────────────────────────────
Write-Head "2. Config File"

if (Test-Path $ConfigFile) {
    Pass-Check "openclaw.json exists"
    try {
        $config = Get-Content $ConfigFile -Raw | ConvertFrom-Json
        Pass-Check "openclaw.json is valid JSON"
    } catch {
        Fail-Check "openclaw.json is invalid JSON: $_"
        $config = $null
    }

    # Check for stale Linux paths
    $content = Get-Content $ConfigFile -Raw
    if ($content -match "/home/ubuntu|/root/") {
        Fail-Check "Stale Linux paths found in openclaw.json — run path replacement"
    } else {
        Pass-Check "No stale Linux paths in config"
    }
} else {
    Fail-Check "openclaw.json missing"
    $config = $null
}

# ─── 3. Brave API key ────────────────────────────────────────────────────────
Write-Head "3. Brave API Key (web_search)"

if ($config) {
    $braveKey = $config.tools?.web?.search?.apiKey
    if ($braveKey -and $braveKey -notmatch "YOUR_") {
        Pass-Check "Brave API key set in tools.web.search.apiKey ($($braveKey.Substring(0,[Math]::Min(6,$braveKey.Length)))...)"
    } else {
        Fail-Check "Brave API key missing from tools.web.search.apiKey — web_search will not work"
    }
}

# ─── 4. Agent workspaces ─────────────────────────────────────────────────────
Write-Head "4. Agent Workspaces"

if ($config -and $config.agents?.list) {
    foreach ($agent in $config.agents.list) {
        $agentId = $agent.id
        $workspace = $agent.workspace -replace "~", $env:USERPROFILE
        $soulPath = "$workspace\SOUL.md"

        if (Test-Path $workspace) {
            if (Test-Path $soulPath) {
                Pass-Check "Agent '$agentId' workspace and SOUL.md present"
            } else {
                Warn-Check "Agent '$agentId' workspace exists but SOUL.md missing"
            }
        } else {
            Fail-Check "Agent '$agentId' workspace not found at $workspace"
        }
    }
} else {
    Warn-Check "No agents found in config"
}

# ─── 5. Cron jobs ────────────────────────────────────────────────────────────
Write-Head "5. Cron Jobs"

$cronFile = "$OpenClawDir\cron\jobs.json"
if (Test-Path $cronFile) {
    $cronData = Get-Content $cronFile -Raw | ConvertFrom-Json
    $jobCount = if ($cronData.jobs) { $cronData.jobs.Count } else { $cronData.Count }
    Pass-Check "cron/jobs.json found ($jobCount jobs)"
} else {
    Warn-Check "cron/jobs.json not found"
}

# ─── 6. Gateway ──────────────────────────────────────────────────────────────
Write-Head "6. Gateway"

$gatewayProc = Get-Process -Name "openclaw*" -ErrorAction SilentlyContinue
if ($gatewayProc) {
    Pass-Check "Gateway process running (PID: $($gatewayProc.Id))"
} else {
    Warn-Check "Gateway not running — start with: openclaw gateway start"
}

try {
    $resp = Invoke-WebRequest -Uri "http://127.0.0.1:18789/" -TimeoutSec 3 -UseBasicParsing
    Pass-Check "Dashboard reachable at http://127.0.0.1:18789/"
} catch {
    Warn-Check "Dashboard not reachable — gateway may need to be started"
}

# ─── 7. Discord tokens ───────────────────────────────────────────────────────
Write-Head "7. Discord Tokens"

if ($config -and $config.channels?.discord?.enabled) {
    foreach ($prop in $config.channels.discord.accounts.PSObject.Properties) {
        $name = $prop.Name
        $token = $prop.Value.token
        if ($token -and $token.Length -gt 20) {
            Pass-Check "discord/$name token present ($($token.Substring(0,8))...)"
        } else {
            Fail-Check "discord/$name token missing"
        }
    }
} else {
    Warn-Check "Discord not enabled or no accounts configured"
}

# ─── 8. Path fix check ───────────────────────────────────────────────────────
Write-Head "8. Windows Path Compatibility"

$jsonFiles = Get-ChildItem -Path $OpenClawDir -Recurse -Filter "*.json" -ErrorAction SilentlyContinue
$linuxPaths = 0
foreach ($f in $jsonFiles) {
    $content = Get-Content $f.FullName -Raw -ErrorAction SilentlyContinue
    if ($content -match "/home/|/root/|/usr/") { $linuxPaths++ }
}
if ($linuxPaths -eq 0) {
    Pass-Check "No Linux paths found in JSON configs"
} else {
    Fail-Check "$linuxPaths JSON files contain Linux paths — these will cause errors"
}

# ─── Summary ─────────────────────────────────────────────────────────────────
Write-Report ""
Write-Report ("=" * 50)
Write-Report "HEALTHCHECK SUMMARY"
Write-Report "  PASS: $Pass"
Write-Report "  WARN: $Warn"
Write-Report "  FAIL: $Fail"
Write-Report ""

if ($Fail -gt 0) {
    Write-Host "[FAIL] Migration has issues — see failures above" -ForegroundColor Red
    Write-Host "See docs/troubleshooting.md for fixes"
    exit 2
} elseif ($Warn -gt 0) {
    Write-Host "[WARN] Migration mostly complete — review warnings" -ForegroundColor Yellow
    exit 1
} else {
    Write-Host "[PASS] Migration successful — all checks passed!" -ForegroundColor Green
    Write-Host "Final step: send a Discord message to Locke to confirm she responds."
    exit 0
}
