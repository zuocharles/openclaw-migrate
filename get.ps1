# OpenClaw Migration — Windows Entry Point
# Usage: iwr -useb https://raw.githubusercontent.com/zuocharles/openclaw-migrate/main/get.ps1 | iex

$RepoUrl = "https://github.com/zuocharles/openclaw-migrate/archive/refs/heads/main.zip"
$Timestamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$TmpDir = "$env:TEMP\openclaw-migrate-$Timestamp"

Write-Host ""
Write-Host "  Downloading openclaw-migrate..."

New-Item -ItemType Directory -Path $TmpDir -Force | Out-Null

$ZipPath = "$TmpDir\repo.zip"
Invoke-WebRequest -Uri $RepoUrl -OutFile $ZipPath -UseBasicParsing

Expand-Archive -Path $ZipPath -DestinationPath $TmpDir -Force

$WizardDir = "$TmpDir\openclaw-migrate-main"

if (-not (Test-Path "$WizardDir\wizard.sh")) {
    Write-Host "  ERROR: Could not find wizard.sh after download."
    Write-Host "  Try: git clone https://github.com/zuocharles/openclaw-migrate.git"
    exit 1
}

Write-Host ""
Write-Host "  openclaw-migrate downloaded to: $WizardDir"
Write-Host ""

# Try to run via Git Bash (most common on Windows dev machines)
$GitBash = "C:\Program Files\Git\bin\bash.exe"
$GitBash2 = "C:\Program Files (x86)\Git\bin\bash.exe"

if (Test-Path $GitBash) {
    Write-Host "  Launching wizard via Git Bash..."
    & $GitBash "$WizardDir\wizard.sh"
} elseif (Test-Path $GitBash2) {
    Write-Host "  Launching wizard via Git Bash..."
    & $GitBash2 "$WizardDir\wizard.sh"
} else {
    # Try WSL
    $WslCheck = Get-Command wsl -ErrorAction SilentlyContinue
    if ($WslCheck) {
        Write-Host "  Launching wizard via WSL..."
        $WslPath = $WizardDir -replace "\\", "/" -replace "C:", "/mnt/c"
        wsl bash "$WslPath/wizard.sh"
    } else {
        Write-Host ""
        Write-Host "  Git Bash and WSL not found."
        Write-Host ""
        Write-Host "  Option 1: Install Git for Windows (includes Git Bash):"
        Write-Host "    https://git-scm.com/download/win"
        Write-Host "    Then re-run this installer."
        Write-Host ""
        Write-Host "  Option 2: Run manually once Git Bash is installed:"
        Write-Host "    bash `"$WizardDir\wizard.sh`""
        Write-Host ""
        Write-Host "  Files downloaded to: $WizardDir"
        exit 1
    }
}
