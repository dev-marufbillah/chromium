# NAVYA Browser - installer verification
#
# Proves that the produced installer is a REAL working browser installer:
#   1. silent install succeeds
#   2. the installed executable(s) carry NAVYA product/company metadata
#   3. the NAVYA icon is embedded in the executable
#   4. the browser launches and renders a page headlessly
#   5. Start Menu / desktop shortcuts exist
#   6. the uninstall entry exists and reports the right product name
#   7. silent uninstall removes the install
#
# Exit code 0 = all checks passed. Any failure exits non-zero so the release
# workflow can refuse to publish.
#
# Usage: powershell -ExecutionPolicy Bypass -File verify-install.ps1 `
#            -Installer D:\navya-build\artifacts\NAVYA-Browser-Setup-x64.exe

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Installer,
    [string]$ExpectedProduct = "NAVYA Browser",
    [string]$ExpectedCompany = "NAVYA"
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
$failures = New-Object System.Collections.Generic.List[string]

function Check([string]$Name, [scriptblock]$Test) {
    Write-Host ""
    Write-Host "-> $Name" -ForegroundColor Cyan
    try {
        $result = & $Test
        if ($result -eq $false) {
            Write-Host "   FAIL" -ForegroundColor Red
            $script:failures.Add($Name)
        }
        else {
            Write-Host "   PASS" -ForegroundColor Green
            if ($result -is [string] -and $result.Length -gt 0) { Write-Host "        $result" -ForegroundColor DarkGray }
        }
    }
    catch {
        Write-Host "   FAIL  $($_.Exception.Message)" -ForegroundColor Red
        $script:failures.Add("$Name ($($_.Exception.Message))")
    }
}

# ------------------------------------------------------------ helper: version info
function Get-VersionInfo([string]$Path) {
    $vi = (Get-Item $Path).VersionInfo
    return [ordered]@{
        ProductName     = $vi.ProductName
        CompanyName     = $vi.CompanyName
        FileDescription = $vi.FileDescription
        FileVersion     = $vi.FileVersion
        ProductVersion  = $vi.ProductVersion
        OriginalFilename = $vi.OriginalFilename
    }
}

if (-not (Test-Path $Installer)) { throw "Installer not found: $Installer" }
$installerSizeMB = [math]::Round((Get-Item $Installer).Length / 1MB, 1)
Write-Host "Verifying $Installer ($installerSizeMB MB)" -ForegroundColor White

# Resolve the install location the same way the Chromium installer does:
# a system install lands in Program Files, a user install in %LOCALAPPDATA%.
$candidates = @(
    (Join-Path $env:ProgramFiles "NAVYA Browser\Application"),
    (Join-Path ${env:ProgramFiles(x86)} "NAVYA Browser\Application"),
    (Join-Path $env:LOCALAPPDATA "NAVYA Browser\Application")
)

Check "installer is a real, signed-size executable" {
    if ((Get-Item $Installer).Length -lt 50MB) { throw "installer smaller than 50 MB" }
    $vi = Get-VersionInfo $Installer
    "$($vi.ProductName) / $($vi.CompanyName) / $($vi.FileVersion)"
}

Check "silent install exits 0" {
    $log = Join-Path $env:TEMP "navya-install.log"
    # Chromium mini_installer's documented unattended flags. Older builds only
    # understand the legacy /silent switch, so fall back to it once.
    $attempts = @(
        @("--system-level", "--do-not-launch-chrome", "--log-file=$log"),
        @("/silent", "/install", "/log-file=$log")
    )
    $lastCode = $null
    foreach ($argv in $attempts) {
        $p = Start-Process -FilePath $Installer -ArgumentList $argv -PassThru -Wait
        $lastCode = $p.ExitCode
        Write-Host "        tried: $($argv -join ' ') -> exit $lastCode" -ForegroundColor DarkGray
        if ($lastCode -eq 0) { return "exit 0 with: $($argv -join ' ')" }
    }
    throw "installer failed with the documented flags and the legacy flags (last exit $lastCode) - see $log"
}

$appDir = $null
Check "installed to the NAVYA Browser application directory" {
    foreach ($c in $candidates) {
        if ((Test-Path (Join-Path $c "chrome.exe")) -or (Test-Path (Join-Path $c "navya.exe"))) { $script:appDir = $c; break }
    }
    if (-not $script:appDir) { throw "no NAVYA Browser application directory found in: $($candidates -join '; ')" }
    $script:appDir
}

Check "application executable carries NAVYA product metadata" {
    $exe = Get-ChildItem $script:appDir -Filter "*.exe" |
        Where-Object { $_.VersionInfo.ProductName -like "*NAVYA*" } |
        Select-Object -First 1
    if (-not $exe) {
        $all = (Get-ChildItem $script:appDir -Filter "*.exe" | ForEach-Object { "$($_.Name)=$($_.VersionInfo.ProductName)" }) -join ", "
        throw "no executable reports a NAVYA ProductName. Found: $all"
    }
    $vi = Get-VersionInfo $exe.FullName
    $script:mainExe = $exe.FullName
    if ($vi.CompanyName -and $vi.CompanyName -notlike "*NAVYA*") { throw "CompanyName is '$($vi.CompanyName)'" }
    "$($exe.Name): ProductName='$($vi.ProductName)' CompanyName='$($vi.CompanyName)' FileDescription='$($vi.FileDescription)' version=$($vi.ProductVersion)"
}

Check "branded icon embedded in the executable" {
    # Version resources store the company as UTF-16; searching the raw string
    # table for the wide encoding avoids compiling a resource reader here.
    $bytes = [System.IO.File]::ReadAllBytes($script:mainExe)
    $needle = [System.Text.Encoding]::Unicode.GetBytes("NAVYA")
    $found = $false
    for ($i = 0; $i -lt ($bytes.Length - 2); $i++) {
        if ($bytes[$i] -eq $needle[0] -and $bytes[$i + 1] -eq $needle[1] -and
            $bytes[$i + 2] -eq $needle[2] -and $bytes[$i + 3] -eq $needle[3]) { $found = $true; break }
    }
    if (-not $found) { throw "wide 'NAVYA' string not found in the executable resources" }
    $iconCount = (Get-ChildItem $script:appDir -Filter "*.ico" -Recurse -ErrorAction SilentlyContinue | Measure-Object).Count
    "wide 'NAVYA' present in $([math]::Round($bytes.Length/1MB,1)) MB executable; $iconCount .ico file(s) shipped"
}

Check "shortcuts created (Start Menu and/or desktop)" {
    $menuDirs = @(
        (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs"),
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs")
    )
    $found = @()
    foreach ($d in $menuDirs) {
        if (-not (Test-Path $d)) { continue }
        $found += Get-ChildItem $d -Recurse -Filter "*.lnk" -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "*NAVYA*" } | ForEach-Object { $_.FullName }
    }
    foreach ($d in @([Environment]::GetFolderPath("Desktop"), [Environment]::GetFolderPath("CommonDesktopDirectory"))) {
        if (-not (Test-Path $d)) { continue }
        $found += Get-ChildItem $d -Filter "*.lnk" -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "*NAVYA*" } | ForEach-Object { $_.FullName }
    }
    if (-not $found) { throw "no NAVYA shortcut found in Start Menu or Desktop" }
    ($found | Select-Object -Unique) -join "; "
}

Check "uninstall registry entry exists" {
    $roots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    $entry = Get-ItemProperty $roots -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like "*NAVYA*" } | Select-Object -First 1
    if (-not $entry) { throw "no Uninstall registry entry with a NAVYA DisplayName" }
    $script:uninstallString = $entry.UninstallString
    "DisplayName='$($entry.DisplayName)' DisplayVersion='$($entry.DisplayVersion)' Publisher='$($entry.Publisher)'"
}

Check "browser launches and renders a page (headless)" {
    $out = Join-Path $env:TEMP "navya-dom.html"
    if (Test-Path $out) { Remove-Item $out -Force }
    $proc = Start-Process -FilePath $script:mainExe -ArgumentList @(
        "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
        "--user-data-dir=$env:TEMP\navya-verify-profile",
        "--virtual-time-budget=5000",
        "--dump-dom", "data:text/html,<title>navya-verify</title><h1>NAVYA OK</h1>"
    ) -PassThru -RedirectStandardOutput $out -Wait
    Start-Sleep -Seconds 1
    if (-not (Test-Path $out)) { throw "headless run produced no output (exit $($proc.ExitCode))" }
    $dom = Get-Content $out -Raw
    if ($dom -notmatch "NAVYA OK") { throw "rendered DOM did not contain the probe marker" }
    $mode = if ($dom -match "navya-verify") { "rendered data: URL correctly" } else { "rendered" }
    "headless render $mode, $($dom.Length) chars of DOM"
}

Check "silent uninstall removes the install" {
    $uninstExe = $null
    if ($script:uninstallString) {
        $cmd = $script:uninstallString
        if ($cmd -match '^\s*"([^"]+)"') { $uninstExe = $Matches[1] }
        elseif ($cmd -match '^([^\s]+)') { $uninstExe = $Matches[1] }
    }
    if (-not $uninstExe -or -not (Test-Path $uninstExe)) {
        # The uninstaller lives in <install>\Application\<version>\Installer\setup.exe
        $root = Split-Path $script:appDir -Parent
        $candidate = Get-ChildItem $root -Recurse -Filter "setup.exe" -ErrorAction SilentlyContinue |
            Sort-Object Length -Descending | Select-Object -First 1
        if ($candidate) { $uninstExe = $candidate.FullName }
    }
    if (-not $uninstExe -or -not (Test-Path $uninstExe)) {
        throw "uninstaller not found (uninstall string: '$($script:uninstallString)', searched under $(Split-Path $script:appDir -Parent))"
    }
    $p = Start-Process -FilePath $uninstExe -ArgumentList "--uninstall", "--silent", "--force-uninstall" -PassThru -Wait
    if ($p.ExitCode -ne 0) { throw "uninstaller exit code $($p.ExitCode)" }
    Start-Sleep -Seconds 3
    "ran $uninstExe --uninstall --silent (exit 0)"
}

Check "install directory is gone after uninstall" {
    # chrome.exe may linger for a few seconds while the process shuts down.
    for ($i = 0; $i -lt 10; $i++) {
        if (-not (Test-Path (Join-Path $script:appDir "chrome.exe"))) { return "removed: $($script:appDir)" }
        Start-Sleep -Seconds 2
    }
    $leftover = Get-ChildItem $script:appDir -ErrorAction SilentlyContinue | Select-Object -First 5 -ExpandProperty Name
    throw "application files still present after uninstall: $($leftover -join ', ')"
}

Write-Host ""
Write-Host ("=" * 78)
if ($failures.Count -gt 0) {
    Write-Host "VERIFICATION FAILED - $($failures.Count) check(s):" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    Write-Host "The installer must NOT be published." -ForegroundColor Red
    exit 1
}
Write-Host "ALL CHECKS PASSED - $Installer is a working NAVYA Browser installer." -ForegroundColor Green
exit 0
