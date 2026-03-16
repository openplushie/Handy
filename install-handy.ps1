#Requires -RunAsAdministrator
<#
.SYNOPSIS
    One-click Remote Handy installer for Windows 11.
    Run this in PowerShell as Administrator. It handles everything.
#>

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$GITEA = "http://192.168.50.8:3200"
$REPO  = "merskies/remote-handy"
$BRANCH = "feature/remote-whisper"
$INSTALL_DIR = Join-Path $env:USERPROFILE "Documents\remote-handy"

function Write-Step($n, $msg) {
    Write-Host ""
    Write-Host "[$n] $msg" -ForegroundColor Cyan
    Write-Host ("-" * 60) -ForegroundColor DarkGray
}

function Test-Command($cmd) {
    return [bool](Get-Command $cmd -ErrorAction SilentlyContinue)
}

function Refresh-Path {
    $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = "$machinePath;$userPath"
}

# -- Preflight --
Write-Host ""
Write-Host "========================================" -ForegroundColor Yellow
Write-Host "  Remote Handy - One-Click Installer"     -ForegroundColor Yellow
Write-Host "========================================" -ForegroundColor Yellow
Write-Host ""
Write-Host "This will install all dependencies, build Handy, and install it."
Write-Host "Total time: ~10-20 min (mostly compile time). Sit back."
Write-Host ""

# -- Step 1: Git --
Write-Step 1 "Checking Git..."
if (-not (Test-Command "git")) {
    Write-Host "Installing Git..." -ForegroundColor Yellow
    winget install --id Git.Git -e --accept-source-agreements --accept-package-agreements --silent
    Refresh-Path
    if (-not (Test-Command "git")) {
        $gitPath = Join-Path $env:ProgramFiles "Git\cmd"
        if (Test-Path $gitPath) { $env:Path += ";$gitPath" }
    }
}
Write-Host "Git: OK" -ForegroundColor Green

# -- Step 2: Rust --
Write-Step 2 "Checking Rust toolchain..."
Refresh-Path
$cargoDir = Join-Path $env:USERPROFILE ".cargo\bin"
if (Test-Path $cargoDir) { $env:Path += ";$cargoDir" }
if (-not (Test-Command "rustup")) {
    Write-Host "Installing Rust via rustup..." -ForegroundColor Yellow
    $rustupInit = Join-Path $env:TEMP "rustup-init.exe"
    Invoke-WebRequest -Uri "https://win.rustup.rs/x86_64" -OutFile $rustupInit
    & $rustupInit -y --default-toolchain stable 2>&1 | Out-Null
    $env:Path += ";$cargoDir"
}
& rustup default stable 2>&1 | Out-Null
$rustVer = & rustc --version
Write-Host "Rust: OK ($rustVer)" -ForegroundColor Green

# -- Step 3: Visual Studio Build Tools --
Write-Step 3 "Checking C++ build tools..."
$vsWherePath = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
$hasCpp = $false
if (Test-Path $vsWherePath) {
    $vsInstalls = & $vsWherePath -products * -requires Microsoft.VisualCpp.Tools.HostX64.TargetX64 -property installationPath 2>$null
    if ($vsInstalls) { $hasCpp = $true }
}
if (-not $hasCpp) {
    Write-Host "Installing Visual Studio Build Tools with C++ workload..." -ForegroundColor Yellow
    Write-Host "(This is the big one - ~2-3 GB download)" -ForegroundColor DarkYellow
    $overrideArgs = '--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended'
    winget install --id Microsoft.VisualStudio.2022.BuildTools -e --accept-source-agreements --accept-package-agreements --silent --override $overrideArgs
    Write-Host "C++ Build Tools: Installed" -ForegroundColor Green
} else {
    Write-Host "C++ Build Tools: OK" -ForegroundColor Green
}

# -- Step 4: Node.js --
Write-Step 4 "Checking Node.js..."
Refresh-Path
if (-not (Test-Command "node")) {
    Write-Host "Installing Node.js LTS..." -ForegroundColor Yellow
    winget install --id OpenJS.NodeJS.LTS -e --accept-source-agreements --accept-package-agreements --silent
    Refresh-Path
}
$nodeVer = & node --version
Write-Host "Node.js: OK ($nodeVer)" -ForegroundColor Green

# -- Step 5: Bun --
Write-Step 5 "Checking Bun..."
Refresh-Path
$bunDir = Join-Path $env:USERPROFILE ".bun\bin"
if (Test-Path $bunDir) { $env:Path += ";$bunDir" }
if (-not (Test-Command "bun")) {
    Write-Host "Installing Bun..." -ForegroundColor Yellow
    powershell -c "irm bun.sh/install.ps1 | iex"
    if (Test-Path $bunDir) { $env:Path += ";$bunDir" }
    Refresh-Path
}
$bunVer = & bun --version
Write-Host "Bun: OK ($bunVer)" -ForegroundColor Green

# -- Step 6: Clone / Update Repo --
Write-Step 6 "Getting source code..."
$gitDir = Join-Path $INSTALL_DIR ".git"
if (Test-Path $gitDir) {
    Write-Host "Repo exists, pulling latest..." -ForegroundColor Yellow
    Push-Location $INSTALL_DIR
    git fetch origin
    git checkout $BRANCH
    git pull origin $BRANCH
    Pop-Location
} else {
    Write-Host "Cloning from Gitea..." -ForegroundColor Yellow
    if (Test-Path $INSTALL_DIR) { Remove-Item $INSTALL_DIR -Recurse -Force }
    git clone "$GITEA/$REPO.git" $INSTALL_DIR
    Push-Location $INSTALL_DIR
    git checkout $BRANCH
    Pop-Location
}
Write-Host "Source: OK" -ForegroundColor Green

# -- Step 7: Install JS deps --
Write-Step 7 "Installing JavaScript dependencies..."
Push-Location $INSTALL_DIR
bun install
Write-Host "Dependencies: OK" -ForegroundColor Green

# -- Step 8: Build --
Write-Step 8 "Building Handy (this takes 5-15 min on first build)..."
Write-Host ""
Write-Host "  Compiling Rust + bundling frontend..." -ForegroundColor DarkYellow
Write-Host "  Go grab a coffee. Seriously." -ForegroundColor DarkYellow
Write-Host ""
bun tauri build 2>&1 | Tee-Object -Variable buildOutput
Pop-Location

# -- Step 9: Find and run installer --
Write-Step 9 "Finding installer..."
$nsisPath = Join-Path $INSTALL_DIR "src-tauri\target\release\bundle\nsis"
$msiPath  = Join-Path $INSTALL_DIR "src-tauri\target\release\bundle\msi"

$installer = Get-ChildItem (Join-Path $nsisPath "*setup*.exe") -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $installer) {
    $installer = Get-ChildItem (Join-Path $msiPath "*.msi") -ErrorAction SilentlyContinue | Select-Object -First 1
}

if ($installer) {
    Write-Host "Found: $($installer.FullName)" -ForegroundColor Green
    Write-Host ""
    Write-Host "Launching installer..." -ForegroundColor Cyan
    Start-Process $installer.FullName
    Write-Host ""
    Write-Host "========================================" -ForegroundColor Green
    Write-Host "  Done! Install Handy when the wizard"   -ForegroundColor Green
    Write-Host "  pops up, then open it from Start Menu." -ForegroundColor Green
    Write-Host "========================================" -ForegroundColor Green
    Write-Host ""
    Write-Host "After opening Handy:" -ForegroundColor Yellow
    Write-Host "  1. Go to Settings > Transcription"
    Write-Host "  2. Switch backend to Remote"
    Write-Host "  3. URL: http://192.168.50.2:9000"
    Write-Host "  4. Click Test Connection - should be green"
    Write-Host "  5. Done. Talk and it transcribes via the 3090 Ti."
    Write-Host ""

    $desktopCopy = Join-Path $env:USERPROFILE "Desktop\Handy-Installer.exe"
    Copy-Item $installer.FullName $desktopCopy -Force
    Write-Host "Installer also copied to Desktop: $desktopCopy" -ForegroundColor DarkGray
} else {
    Write-Host "Build completed but could not find installer automatically." -ForegroundColor Red
    $bundlePath = Join-Path $INSTALL_DIR "src-tauri\target\release\bundle"
    Write-Host "Check: $bundlePath" -ForegroundColor Yellow
}
