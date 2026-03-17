#Requires -RunAsAdministrator
<#
.SYNOPSIS
    One-click Remote Handy installer for Windows 11.
    Run this in PowerShell as Administrator. It handles everything.
#>

# NOTE: We use "Continue" globally because native .exe commands (git, rustup, winget, bun)
# write progress/info to stderr, and "Stop" treats ANY stderr as a terminating error.
# We check $LASTEXITCODE manually after critical commands instead.
$ErrorActionPreference = "Continue"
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

function Assert-Exit($msg) {
    if ($LASTEXITCODE -ne 0) {
        Write-Host "FAILED: $msg (exit code $LASTEXITCODE)" -ForegroundColor Red
        exit 1
    }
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
    winget install --id Git.Git -e --accept-source-agreements --accept-package-agreements --silent 2>&1 | Out-Host
    Refresh-Path
    if (-not (Test-Command "git")) {
        $gitPath = Join-Path $env:ProgramFiles "Git\cmd"
        if (Test-Path $gitPath) { $env:Path += ";$gitPath" }
    }
    if (-not (Test-Command "git")) {
        Write-Host "FAILED: Git install did not succeed. Please install Git manually and re-run." -ForegroundColor Red
        exit 1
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
    Invoke-WebRequest -Uri "https://win.rustup.rs/x86_64" -OutFile $rustupInit -ErrorAction Stop
    & $rustupInit -y --default-toolchain stable 2>&1 | Out-Host
    $env:Path += ";$cargoDir"
}
# rustup writes info messages to stderr - this is normal, ignore stderr
& rustup default stable 2>&1 | Out-Host
if (-not (Test-Command "rustc")) {
    Write-Host "FAILED: Rust install did not succeed." -ForegroundColor Red
    exit 1
}
$rustVer = (& rustc --version 2>&1) -join ""
Write-Host "Rust: OK ($rustVer)" -ForegroundColor Green

# -- Step 3: Visual Studio Build Tools --
Write-Step 3 "Checking C++ build tools..."
$vsWherePath = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
$hasCpp = $false
if (Test-Path $vsWherePath) {
    $vsInstalls = & $vsWherePath -products * -requires Microsoft.VisualCpp.Tools.HostX64.TargetX64 -property installationPath 2>&1
    if ($vsInstalls) { $hasCpp = $true }
}
if (-not $hasCpp) {
    Write-Host "Installing Visual Studio Build Tools with C++ workload..." -ForegroundColor Yellow
    Write-Host "(This is the big one - ~2-3 GB download)" -ForegroundColor DarkYellow
    $overrideArgs = '--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended'
    winget install --id Microsoft.VisualStudio.2022.BuildTools -e --accept-source-agreements --accept-package-agreements --silent --override $overrideArgs 2>&1 | Out-Host
    Write-Host "C++ Build Tools: Installed" -ForegroundColor Green
} else {
    Write-Host "C++ Build Tools: OK" -ForegroundColor Green
}

# -- Step 4: Node.js --
Write-Step 4 "Checking Node.js..."
Refresh-Path
if (-not (Test-Command "node")) {
    Write-Host "Installing Node.js LTS..." -ForegroundColor Yellow
    winget install --id OpenJS.NodeJS.LTS -e --accept-source-agreements --accept-package-agreements --silent 2>&1 | Out-Host
    Refresh-Path
}
if (-not (Test-Command "node")) {
    Write-Host "FAILED: Node.js install did not succeed." -ForegroundColor Red
    exit 1
}
$nodeVer = (& node --version 2>&1) -join ""
Write-Host "Node.js: OK ($nodeVer)" -ForegroundColor Green

# -- Step 5: Bun --
Write-Step 5 "Checking Bun..."
Refresh-Path
$bunDir = Join-Path $env:USERPROFILE ".bun\bin"
if (Test-Path $bunDir) { $env:Path += ";$bunDir" }
if (-not (Test-Command "bun")) {
    Write-Host "Installing Bun..." -ForegroundColor Yellow
    powershell -c "irm bun.sh/install.ps1 | iex" 2>&1 | Out-Host
    if (Test-Path $bunDir) { $env:Path += ";$bunDir" }
    Refresh-Path
}
if (-not (Test-Command "bun")) {
    Write-Host "FAILED: Bun install did not succeed." -ForegroundColor Red
    exit 1
}
$bunVer = (& bun --version 2>&1) -join ""
Write-Host "Bun: OK ($bunVer)" -ForegroundColor Green

# -- Step 5b: LLVM (needed by bindgen for Rust FFI bindings) --
Write-Step "5b" "Checking LLVM / libclang..."
Refresh-Path
$llvmBin = Join-Path $env:ProgramFiles "LLVM\bin"
if (Test-Path (Join-Path $llvmBin "libclang.dll")) {
    Write-Host "LLVM: OK (found libclang.dll)" -ForegroundColor Green
} else {
    Write-Host "Installing LLVM (needed for Rust bindgen)..." -ForegroundColor Yellow
    winget install --id LLVM.LLVM -e --accept-source-agreements --accept-package-agreements --silent 2>&1 | Out-Host
    Refresh-Path
}
# Ensure LIBCLANG_PATH is set for this session and permanently
if (-not $env:LIBCLANG_PATH) {
    $env:LIBCLANG_PATH = $llvmBin
}
if (-not [System.Environment]::GetEnvironmentVariable("LIBCLANG_PATH", "User")) {
    [System.Environment]::SetEnvironmentVariable("LIBCLANG_PATH", $llvmBin, "User")
}
Write-Host "LIBCLANG_PATH: $env:LIBCLANG_PATH" -ForegroundColor Green

# -- Step 5c: Vulkan SDK (needed by whisper-rs for GPU acceleration) --
Write-Step "5c" "Checking Vulkan SDK..."
Refresh-Path
if ($env:VULKAN_SDK -and (Test-Path $env:VULKAN_SDK)) {
    Write-Host "Vulkan SDK: OK ($env:VULKAN_SDK)" -ForegroundColor Green
} else {
    Write-Host "Installing Vulkan SDK (needed for GPU-accelerated Whisper)..." -ForegroundColor Yellow
    winget install --id KhronosGroup.VulkanSDK -e --accept-source-agreements --accept-package-agreements --silent 2>&1 | Out-Host
    Refresh-Path
    # Vulkan SDK installer sets VULKAN_SDK as machine env var; pick it up
    $vulkanFromMachine = [System.Environment]::GetEnvironmentVariable("VULKAN_SDK", "Machine")
    if ($vulkanFromMachine) { $env:VULKAN_SDK = $vulkanFromMachine }
}
if (-not $env:VULKAN_SDK) {
    # Try common default path
    $defaultVulkan = "C:\VulkanSDK"
    $latestVulkan = Get-ChildItem $defaultVulkan -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if ($latestVulkan) { $env:VULKAN_SDK = $latestVulkan.FullName }
}
Write-Host "VULKAN_SDK: $env:VULKAN_SDK" -ForegroundColor Green

# -- Step 5d: CMake (needed to build whisper.cpp C library) --
Write-Step "5d" "Checking CMake..."
Refresh-Path
if (-not (Test-Command "cmake")) {
    Write-Host "Installing CMake..." -ForegroundColor Yellow
    winget install --id Kitware.CMake -e --accept-source-agreements --accept-package-agreements --silent 2>&1 | Out-Host
    Refresh-Path
    # CMake default install path
    $cmakeBin = Join-Path $env:ProgramFiles "CMake\bin"
    if (Test-Path $cmakeBin) { $env:Path += ";$cmakeBin" }
}
if (-not (Test-Command "cmake")) {
    Write-Host "FAILED: CMake install did not succeed. Please install CMake manually and re-run." -ForegroundColor Red
    exit 1
}
$cmakeVer = (& cmake --version 2>&1 | Select-Object -First 1) -join ""
Write-Host "CMake: OK ($cmakeVer)" -ForegroundColor Green

# -- Step 6: Clone / Update Repo --
Write-Step 6 "Getting source code..."
$gitDir = Join-Path $INSTALL_DIR ".git"
if (Test-Path $gitDir) {
    Write-Host "Repo exists, pulling latest..." -ForegroundColor Yellow
    Push-Location $INSTALL_DIR
    & git fetch origin 2>&1 | Out-Host
    & git checkout $BRANCH 2>&1 | Out-Host
    & git pull origin $BRANCH 2>&1 | Out-Host
    Pop-Location
} else {
    Write-Host "Cloning from Gitea..." -ForegroundColor Yellow
    if (Test-Path $INSTALL_DIR) { Remove-Item $INSTALL_DIR -Recurse -Force }
    & git clone "$GITEA/$REPO.git" $INSTALL_DIR 2>&1 | Out-Host
    Assert-Exit "git clone failed"
    Push-Location $INSTALL_DIR
    & git checkout $BRANCH 2>&1 | Out-Host
    Assert-Exit "git checkout failed"
    Pop-Location
}
Write-Host "Source: OK" -ForegroundColor Green

# -- Step 7: Install JS deps --
Write-Step 7 "Installing JavaScript dependencies..."
Push-Location $INSTALL_DIR
& bun install 2>&1 | Out-Host
Assert-Exit "bun install failed"
Write-Host "Dependencies: OK" -ForegroundColor Green

# -- Step 8: Build --
Write-Step 8 "Building Handy (this takes 5-15 min on first build)..."
Write-Host ""
Write-Host "  Compiling Rust + bundling frontend..." -ForegroundColor DarkYellow
Write-Host "  Go grab a coffee. Seriously." -ForegroundColor DarkYellow
Write-Host ""
& bun tauri build 2>&1 | Out-Host
Assert-Exit "bun tauri build failed"
Pop-Location

# -- Step 9: Find and run installer --
Write-Step 9 "Finding installer..."
$nsisPath = Join-Path $INSTALL_DIR (Join-Path "src-tauri" (Join-Path "target" (Join-Path "release" (Join-Path "bundle" "nsis"))))
$msiPath  = Join-Path $INSTALL_DIR (Join-Path "src-tauri" (Join-Path "target" (Join-Path "release" (Join-Path "bundle" "msi"))))

$installer = $null
if (Test-Path $nsisPath) {
    $installer = Get-ChildItem -Path $nsisPath -Filter "*setup*.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
}
if ((-not $installer) -and (Test-Path $msiPath)) {
    $installer = Get-ChildItem -Path $msiPath -Filter "*.msi" -ErrorAction SilentlyContinue | Select-Object -First 1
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
    Copy-Item $installer.FullName $desktopCopy -Force -ErrorAction SilentlyContinue
    Write-Host "Installer also copied to Desktop: $desktopCopy" -ForegroundColor DarkGray
} else {
    Write-Host "Build completed but could not find installer automatically." -ForegroundColor Red
    $bundlePath = Join-Path $INSTALL_DIR (Join-Path "src-tauri" (Join-Path "target" (Join-Path "release" "bundle")))
    Write-Host "Check: $bundlePath" -ForegroundColor Yellow
}
