# NAVYA Browser - Windows x64 build driver
#
# Works on a GitHub-hosted windows-latest runner (Visual Studio 2026, ~147 GB
# free on D:) and on any self-hosted Windows machine with the same toolchain.
#
# Produces a real Chromium-based NAVYA Browser mini_installer.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File navya-branding-kit\build\build-windows.ps1 `
#       -RepoRoot <path to this repository checkout>
#
# Optional:
#   -WorkRoot D:\nb             where Chromium is fetched and built
#   -ChromiumRevision <sha>     pin the build (default: CHROMIUM-PIN.json)
#   -SkipSync                   reuse an existing, already-synced src tree
#   -Jobs 4                     ninja parallelism (default: core count)
#   -Official                   is_official_build=true (ThinLTO + PGO; much
#                               slower - use on a machine you own, not in CI)

[CmdletBinding()]
param(
    [string]$WorkRoot = "",
    [string]$RepoRoot = (Resolve-Path "$PSScriptRoot\..\..").Path,
    [string]$ChromiumRevision = "",
    [switch]$SkipSync,
    [int]$Jobs = 0,
    [switch]$Official
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
$script:Timer = [System.Diagnostics.Stopwatch]::StartNew()

function Write-Step([string]$Text) {
    Write-Host ""
    Write-Host ("=" * 78) -ForegroundColor DarkCyan
    Write-Host ("[+{0,6:N0}s] {1}" -f $script:Timer.Elapsed.TotalSeconds, $Text) -ForegroundColor Cyan
    Write-Host ("=" * 78) -ForegroundColor DarkCyan
}
function Write-Ok([string]$Text) { Write-Host "  OK   $Text" -ForegroundColor Green }
function Write-Warn2([string]$Text) { Write-Host "  WARN $Text" -ForegroundColor Yellow }
function Fail([string]$Text) { throw $Text }

function Invoke-Checked {
    param(
        [Parameter(Mandatory)][string]$Exe,
        [string[]]$Arguments = @(),
        [string]$WorkDir = (Get-Location).Path
    )
    Write-Host "  > $Exe $($Arguments -join ' ')" -ForegroundColor DarkGray
    Push-Location $WorkDir
    try {
        & $Exe @Arguments
        if ($LASTEXITCODE -ne 0) { Fail "$Exe exited with code $LASTEXITCODE" }
    }
    finally { Pop-Location }
}

# ---------------------------------------------------------------- work root
if (-not $WorkRoot) {
    if (Test-Path "D:\") {
        $WorkRoot = "D:\nb"
    }
    elseif ($env:RUNNER_TEMP) {
        $WorkRoot = Join-Path $env:RUNNER_TEMP "navya-build"
    }
    else {
        $WorkRoot = "C:\navya-build"
    }
}
$src = Join-Path $WorkRoot "chromium\src"
Write-Host "build root: $WorkRoot"

# ---------------------------------------------------------------- preflight
Write-Step "Preflight"

$driveLetter = (Split-Path -Qualifier $WorkRoot).TrimEnd(':')
$disk = Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue
$freeGB = if ($disk) { [math]::Round($disk.Free / 1GB, 1) } else { 0 }
$cores = [Environment]::ProcessorCount
$ramGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)

Write-Host "  drive $($driveLetter): free : $freeGB GB"
Write-Host "  logical cores    : $cores"
Write-Host "  physical RAM     : $ramGB GB"

if ($freeGB -lt 90) {
    Fail "Only $freeGB GB free on $($driveLetter):. Chromium needs ~100 GB (150 GB comfortable). Point -WorkRoot at a larger drive."
}
if ($cores -lt 8) { Write-Warn2 "Only $cores cores - the build will be slow (several hours)." }
if ($ramGB -lt 28) { Write-Warn2 "Less than 32 GB RAM ($ramGB GB) - link steps may sputter." }

# Git must not rewrite line endings and must allow long paths, or the Chromium
# checkout breaks in ways that are miserable to diagnose.
git config --global core.autocrlf false
git config --global core.filemode false
git config --global core.longpaths true
git config --global core.preloadindex true
git config --global gc.auto 256
Write-Ok "git configured for a Chromium checkout"

# Long path support (needs elevation; the hosted runner has it).
try {
    New-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" `
        -Name LongPathsEnabled -Value 1 -PropertyType DWORD -Force | Out-Null
    Write-Ok "LongPathsEnabled=1"
}
catch { Write-Warn2 "could not set LongPathsEnabled (paths may still work)" }

# Windows Defender scanning the build tree is a documented major slowdown.
try {
    Add-MpPreference -ExclusionPath $WorkRoot -ErrorAction Stop
    Write-Ok "Defender exclusion added for $WorkRoot"
}
catch { Write-Warn2 "could not add a Defender exclusion (continuing)" }

$env:DEPOT_TOOLS_WIN_TOOLCHAIN = "0"
$env:GYP_MSVS_VERSION = ""
Remove-Item Env:GYP_MSVS_VERSION -ErrorAction SilentlyContinue
$env:DEPOT_TOOLS_UPDATE = "1"

# ---------------------------------------------------------------- toolchain
Write-Step "Visual Studio + depot_tools"

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $vswhere)) { Fail "vswhere.exe not found - Visual Studio is not installed." }
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationVersion
if (-not $vs) { Fail "No Visual Studio installation with the C++ toolchain found." }
$vsMajor = [int]($vs.Split('.')[0])
Write-Host "  Visual Studio : $vs"
if ($vsMajor -lt 18) {
    Fail "Chromium requires Visual Studio 2026 (>=18.0.0); found $vs. Use the windows-latest runner label (VS 2026) or install VS 2026."
}
Write-Ok "Visual Studio $vsMajor satisfies Chromium's >=18 requirement"

foreach ($tool in @("git", "python", "gclient", "gn", "autoninja")) {
    $cmd = Get-Command $tool -ErrorAction SilentlyContinue
    if ($cmd) { Write-Ok "$tool -> $($cmd.Source)" }
    elseif ($tool -in @("gclient", "gn", "autoninja")) { Write-Warn2 "$tool not on PATH yet (depot_tools step must run first)" }
    else { Fail "'$tool' is not on PATH." }
}

# ---------------------------------------------------------------- checkout
Write-Step "Chromium source"

$pinFile = Join-Path $RepoRoot "navya-branding-kit\CHROMIUM-PIN.json"
if (-not $ChromiumRevision -and (Test-Path $pinFile)) {
    $ChromiumRevision = (Get-Content $pinFile -Raw | ConvertFrom-Json).chromiumCommit
    Write-Host "  revision from CHROMIUM-PIN.json: $ChromiumRevision"
}

if (-not $SkipSync) {
    New-Item -ItemType Directory -Force -Path (Join-Path $WorkRoot "chromium") | Out-Null
    if (-not (Test-Path (Join-Path $src "BUILD.gn"))) {
        Write-Host "  fetching Chromium (no history) - 30-60 min on a fast connection"
        Invoke-Checked -Exe "cmd.exe" -Arguments @("/c", "fetch --no-history chromium") -WorkDir (Join-Path $WorkRoot "chromium")
    }
    else {
        Write-Host "  reusing existing Chromium checkout at $src"
    }

    if ($ChromiumRevision) {
        $head = (& git -C $src rev-parse HEAD 2>$null)
        if ($head -and $head.Trim() -ne $ChromiumRevision) {
            Write-Host "  pinning to $ChromiumRevision"
            Invoke-Checked -Exe "git" -Arguments @("checkout", "--force", $ChromiumRevision) -WorkDir $src
            Invoke-Checked -Exe "gclient" -Arguments @("sync", "--force", "--reset", "--delete_unversioned_trees", "-r", $ChromiumRevision) -WorkDir $src
        }
    }
    Invoke-Checked -Exe "gclient" -Arguments @("runhooks") -WorkDir $src
}

$chromiumHead = (& git -C $src rev-parse HEAD).Trim()
$versionFile = Get-Content (Join-Path $src "chrome\VERSION")
$version = (($versionFile | Where-Object { $_ -match '^(MAJOR|MINOR|BUILD|PATCH)=' }) -replace '^[A-Z]+=', '') -join '.'
Write-Ok "chromium HEAD   : $chromiumHead"
Write-Ok "product version : $version"

# ---------------------------------------------------------------- branding
Write-Step "Applying NAVYA branding"

$patcher = Join-Path $RepoRoot "navya-branding-kit\apply-branding.py"
if (-not (Test-Path $patcher)) { Fail "Branding patcher not found at $patcher" }

& python $patcher --chromium-root $src
if ($LASTEXITCODE -ne 0) { Fail "Branding patch failed - refusing to build an unbranded browser." }

$brandingTxt = Get-Content (Join-Path $src "chrome\app\theme\chromium\BRANDING") -Raw
if ($brandingTxt -notmatch 'PRODUCT_FULLNAME=NAVYA Browser') {
    Fail "BRANDING does not contain PRODUCT_FULLNAME=NAVYA Browser after patching."
}
Write-Ok "BRANDING verified in the source tree"

# ---------------------------------------------------------------- gn
Write-Step "Configuring the build (out\navya)"

$outDir = Join-Path $src "out\navya"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$outRel = "out/navya"

# Non-official release: no ThinLTO/PGO/orderfile, which is what makes an
# "official" build take far longer than a CI job window allows. The binary is
# still a fully optimised release build of the real browser.
$argsLines = @(
    'is_debug = false',
    'is_component_build = false',
    'symbol_level = 0',
    'blink_symbol_level = 0',
    'v8_symbol_level = 0',
    'is_official_build = ' + $(if ($Official) { 'true' } else { 'false' }),
    'is_clang = true',
    'use_thin_lto = false',
    'chrome_pgo_phase = 0',
    'target_cpu = "x64"',
    'enable_nacl = false',
    'proprietary_codecs = false',
    'ffmpeg_branding = "Chromium"',
    'enable_widevine = false',
    'enable_iterator_debugging = false',
    'treat_warnings_as_errors = false',
    'is_chrome_branded = false',
    'dcheck_always_on = false'
)
Set-Content -Path (Join-Path $outDir "args.gn") -Value ($argsLines -join "`r`n") -Encoding ASCII
$argsLines | ForEach-Object { Write-Host "  | $_" -ForegroundColor DarkGray }

Invoke-Checked -Exe "gn" -Arguments @("gen", $outRel) -WorkDir $src

# ---------------------------------------------------------------- build
Write-Step "Compiling (mini_installer)"

$ninjaArgs = @("-C", $outRel, "mini_installer")
if ($Jobs -gt 0) { $ninjaArgs = @("-j", "$Jobs") + $ninjaArgs }
$buildLog = Join-Path $WorkRoot "ninja.log"
Write-Host "  logging to $buildLog"

$buildStart = Get-Date
& autoninja @ninjaArgs 2>&1 | Tee-Object -FilePath $buildLog
$ninjaExit = $LASTEXITCODE
$buildMins = [math]::Round(((Get-Date) - $buildStart).TotalMinutes, 1)
Write-Host "  build finished in $buildMins min (exit $ninjaExit)"

if ($ninjaExit -ne 0) {
    Write-Host ""
    Write-Host "---- last 40 lines of the build log ----" -ForegroundColor Red
    Get-Content $buildLog -Tail 40 | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
    Fail "autoninja failed with exit code $ninjaExit after $buildMins min. Full log: $buildLog"
}
Write-Ok "compile finished in $buildMins min"

# ---------------------------------------------------------------- collect
Write-Step "Collecting the installer"

# The mini_installer target writes out\<dir>\mini_installer.exe at the top of the
# build directory. Older layouts also produced out\<dir>\mini_installer\*.exe,
# so look in both places rather than guessing one.
$candidates = @()
$candidates += Get-ChildItem -Path $outDir -Filter "mini_installer.exe" -ErrorAction SilentlyContinue
$candidates += Get-ChildItem -Path (Join-Path $outDir "mini_installer") -Filter "*.exe" -Recurse -ErrorAction SilentlyContinue
$built = $candidates | Sort-Object Length -Descending | Select-Object -First 1

if (-not $built) {
    Write-Host "  build dir listing (top level):" -ForegroundColor Yellow
    Get-ChildItem $outDir -File -ErrorAction SilentlyContinue | Select-Object -First 25 Name, Length | Format-Table | Out-String | Write-Host
    Fail "No mini_installer.exe produced. The compile may have finished for a different target."
}
if ($built.Length -lt 50MB) {
    Fail "Installer candidate '$($built.Name)' is only $([math]::Round($built.Length/1MB,1)) MB - that is not a real Chromium installer."
}

$artifactDir = Join-Path $WorkRoot "artifacts"
New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null
$installer = Join-Path $artifactDir "NAVYA-Browser-Setup-x64.exe"
Copy-Item $built.FullName $installer -Force
$hash = (Get-FileHash -Path $installer -Algorithm SHA256).Hash.ToLowerInvariant()
$sizeBytes = (Get-Item $installer).Length

Write-Ok "source   : $($built.FullName)"
Write-Ok "installer: $installer"
Write-Ok "size     : $([math]::Round($sizeBytes/1MB,1)) MB"
Write-Ok "sha256   : $hash"

Set-Content -Path "$installer.sha256" -Value "$hash  NAVYA-Browser-Setup-x64.exe" -Encoding ASCII

$buildInfo = [ordered]@{
    product          = "NAVYA Browser"
    platform         = "windows"
    arch             = "x64"
    version          = $version
    tag              = "v1.0.0"
    chromiumRevision = $chromiumHead
    builtAtUtc       = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    installer        = "NAVYA-Browser-Setup-x64.exe"
    sizeBytes        = $sizeBytes
    sha256           = $hash
    buildMinutes     = $buildMins
    buildProfile     = $(if ($Official) { "official" } else { "release (no ThinLTO/PGO)" })
    vsVersion        = $vs
    brandingApplied  = $true
    machine          = [ordered]@{ cores = $cores; ramGB = $ramGB; freeDiskGB = $freeGB }
}
$buildInfo | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $artifactDir "build-info.json") -Encoding UTF8

# ---------------------------------------------------------------- verify
Write-Step "Install / launch / uninstall verification"
$verifier = Join-Path $RepoRoot "navya-branding-kit\build\verify-install.ps1"
& powershell -NoProfile -ExecutionPolicy Bypass -File $verifier -Installer $installer
if ($LASTEXITCODE -ne 0) { Fail "Install verification FAILED - the installer will not be published." }
Write-Ok "install verification passed"

Write-Step "Done in $([math]::Round($script:Timer.Elapsed.TotalMinutes,1)) minutes"
Get-ChildItem $artifactDir | ForEach-Object { Write-Host ("  {0,-34} {1,14:N0} B" -f $_.Name, $_.Length) }
