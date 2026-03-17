#Requires -RunAsAdministrator
Set-ExecutionPolicy Bypass -Scope Process -Force
<#
.SYNOPSIS
    Automated dev tools setup for Azure VM provisioning.

.DESCRIPTION
    Installs the following tools silently:
      - Node.js v22.22.1 (exact version enforced)
      - Git for Windows (latest; skipped if any version already installed)
      - GitHub Desktop (latest; skipped if any version already installed)
      - Visual Studio Code (latest; skipped if any version already installed)
      - Claude Code CLI (latest; skipped if already installed)

    Idempotent — safe to run multiple times.
    Writes a detailed log to C:\Logs\DevToolsSetup\setup-<timestamp>.log

.NOTES
    Must be run as Administrator.
    Tested on Windows 10/11 and Windows Server 2022.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ─────────────────────────────────────────────
#  Configuration
# ─────────────────────────────────────────────
$NODE_REQUIRED_VERSION = '22.22.1'
$NODE_MSI_URL          = "https://nodejs.org/dist/v${NODE_REQUIRED_VERSION}/node-v${NODE_REQUIRED_VERSION}-x64.msi"

# GitHub Desktop: resolved dynamically from GitHub releases API at runtime
$GITHUB_DESKTOP_API_URL = 'https://api.github.com/repos/desktop/desktop/releases/latest'

# VS Code: Microsoft's stable redirect always points to the current latest
$VSCODE_URL            = 'https://code.visualstudio.com/sha/download?build=stable&os=win32-x64-user'

# Git for Windows: resolved dynamically from GitHub releases API at runtime
$GIT_API_URL           = 'https://api.github.com/repos/git-for-windows/git/releases/latest'

$TempDir               = Join-Path $env:TEMP 'DevToolsSetup'
$LogDir                = 'C:\Logs\DevToolsSetup'
$LogFile               = Join-Path $LogDir "setup-$(Get-Date -Format 'yyyyMMdd-HHmmss').log"

# ─────────────────────────────────────────────
#  Logging
# ─────────────────────────────────────────────
function Initialize-Log {
    if (-not (Test-Path $LogDir)) {
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    }
    $header = @"
========================================================
  Azure VM Dev Tools Setup Log
  Date    : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
  Host    : $env:COMPUTERNAME
  User    : $env:USERNAME
  OS      : $([System.Environment]::OSVersion.VersionString)
  LogFile : $LogFile
========================================================
"@
    $header | Out-File -FilePath $LogFile -Encoding UTF8
}

function Write-Log {
    param(
        [string]$Level,   # INFO | SKIP | OK | ERROR | STEP
        [string]$Message
    )
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line      = "[$timestamp] [$Level] $Message"
    # Always write to log file
    $line | Out-File -FilePath $LogFile -Append -Encoding UTF8
}

# ─────────────────────────────────────────────
#  Console + Log combined output helpers
# ─────────────────────────────────────────────
function Write-Header {
    param([string]$Title)
    $separator = '=' * 60
    Write-Host ''
    Write-Host $separator       -ForegroundColor Cyan
    Write-Host "  $Title"       -ForegroundColor Cyan
    Write-Host $separator       -ForegroundColor Cyan
    Write-Log 'INFO' ('=' * 40)
    Write-Log 'INFO' "SECTION: $Title"
    Write-Log 'INFO' ('=' * 40)
}

function Write-Step {
    param([string]$Message)
    Write-Host "[*] $Message" -ForegroundColor Yellow
    Write-Log 'STEP' $Message
}

function Write-OK {
    param([string]$Message)
    Write-Host "[+] $Message" -ForegroundColor Green
    Write-Log 'OK' $Message
}

function Write-Skip {
    param([string]$Message)
    Write-Host "[-] SKIP: $Message" -ForegroundColor DarkGray
    Write-Log 'SKIP' $Message
}

function Write-Fail {
    param([string]$Message)
    Write-Host "[!] ERROR: $Message" -ForegroundColor Red
    Write-Log 'ERROR' $Message
}

# ─────────────────────────────────────────────
#  Helpers
# ─────────────────────────────────────────────
function Ensure-TempDir {
    if (-not (Test-Path $TempDir)) {
        New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
    }
}

function Download-File {
    param(
        [string]$Url,
        [string]$Destination,
        [string]$Label
    )
    Write-Step "Downloading $Label ..."
    Write-Log 'INFO' "Download URL: $Url"
    Write-Log 'INFO' "Destination : $Destination"
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add('User-Agent', 'Mozilla/5.0 (Windows NT; DevSetup Script)')
        $wc.DownloadFile($Url, $Destination)
        $sizeMB = [Math]::Round((Get-Item $Destination).Length / 1MB, 2)
        Write-OK "Downloaded: $Destination ($sizeMB MB)"
        Write-Log 'INFO' "Download complete. Size: $sizeMB MB"
    } catch {
        throw "Failed to download ${Label}: $_"
    }
}

function Get-RegistryDisplayName {
    param($Entry)
    $prop = $Entry.PSObject.Properties['DisplayName']
    if ($prop) { return $prop.Value } else { return $null }
}

function Get-RegistryDisplayVersion {
    param($Entry)
    $prop = $Entry.PSObject.Properties['DisplayVersion']
    if ($prop) { return $prop.Value } else { return $null }
}

function Get-InstalledVersion {
    param([string]$NamePattern)

    $registryPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    foreach ($path in $registryPaths) {
        try {
            $entries = Get-ItemProperty $path -ErrorAction SilentlyContinue | Where-Object {
                $name = Get-RegistryDisplayName $_
                $name -and $name -match $NamePattern
            }
            if ($entries) {
                $found = $entries | Select-Object -First 1
                $ver   = Get-RegistryDisplayVersion $found
                $name  = Get-RegistryDisplayName $found
                Write-Log 'INFO' "Registry match [$path]: '$name' version '$ver'"
                return $ver
            }
        } catch {
            Write-Log 'INFO' "Registry hive skipped [$path]: $_"
        }
    }
    return $null
}

function Compare-SemVer {
    param([string]$a, [string]$b)
    $partsA = $a -split '\.' | ForEach-Object { [int]$_ }
    $partsB = $b -split '\.' | ForEach-Object { [int]$_ }
    $len    = [Math]::Max($partsA.Count, $partsB.Count)
    for ($i = 0; $i -lt $len; $i++) {
        $va = if ($i -lt $partsA.Count) { $partsA[$i] } else { 0 }
        $vb = if ($i -lt $partsB.Count) { $partsB[$i] } else { 0 }
        if ($va -lt $vb) { return -1 }
        if ($va -gt $vb) { return  1 }
    }
    return 0
}

# ─────────────────────────────────────────────
#  1. Node.js
# ─────────────────────────────────────────────
function Install-NodeJS {
    Write-Header 'Node.js'
    Write-Log 'INFO' "Required version: $NODE_REQUIRED_VERSION"

    $installedRaw = Get-InstalledVersion -NamePattern 'Node\.js|nodejs'

    if ($installedRaw) {
        $installed = $installedRaw.TrimStart('v')
        $cmp = Compare-SemVer -a $installed -b $NODE_REQUIRED_VERSION
        Write-Log 'INFO' "Installed: $installed | Required: $NODE_REQUIRED_VERSION | Compare result: $cmp"

        switch ($cmp) {
            0 {
                Write-Skip "Node.js $installed is already installed and matches the required version."
                return
            }
            1 {
                Write-Step "Node.js $installed is NEWER than required $NODE_REQUIRED_VERSION. Uninstalling before installing correct version..."
                Write-Log 'INFO' "Will uninstall Node.js $installed and replace with $NODE_REQUIRED_VERSION"
            }
            -1 {
                Write-Step "Node.js $installed is OLDER than required $NODE_REQUIRED_VERSION. Uninstalling before installing correct version..."
                Write-Log 'INFO' "Will uninstall Node.js $installed and replace with $NODE_REQUIRED_VERSION"
            }
        }
    } else {
        Write-Step "Node.js not found. Installing v${NODE_REQUIRED_VERSION} ..."
        Write-Log 'INFO' 'No existing Node.js installation detected in registry.'
    }

    Ensure-TempDir

    # Remove any stale/partial Node.js MSI registrations before installing.
    Write-Step 'Checking for stale Node.js MSI registrations ...'
    $staleKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($hive in $staleKeys) {
        Get-ItemProperty $hive -ErrorAction SilentlyContinue | Where-Object {
            $name = Get-RegistryDisplayName $_
            $name -and $name -match 'Node\.js|nodejs'
        } | ForEach-Object {
            $productCode = $_.PSChildName
            $displayName = Get-RegistryDisplayName $_
            if ($productCode -match '^\{[0-9A-Fa-f\-]+\}$') {
                Write-Step "Removing stale registration: $displayName ($productCode)"
                Write-Log 'INFO' "Uninstalling stale: $displayName | ProductCode: $productCode"
                $r = Start-Process 'msiexec.exe' -ArgumentList "/x $productCode /qn /norestart" -Wait -PassThru
                Write-Log 'INFO' "Stale uninstall exit code: $($r.ExitCode)"
                Write-Step "Uninstall exit code: $($r.ExitCode)"
            }
        }
    }

    $msiPath = Join-Path $TempDir "node-v${NODE_REQUIRED_VERSION}-x64.msi"
    $msiLog  = Join-Path $LogDir  "node-msi-install.log"
    Download-File -Url $NODE_MSI_URL -Destination $msiPath -Label "Node.js v${NODE_REQUIRED_VERSION}"

    Write-Step 'Running Node.js installer (silent) ...'
    Write-Log 'INFO' "MSI path : $msiPath"
    Write-Log 'INFO' "MSI log  : $msiLog"

    $result = Start-Process -FilePath 'msiexec.exe' `
        -ArgumentList "/i `"$msiPath`" /qn /norestart /l*v `"$msiLog`"" `
        -Wait -PassThru

    Write-Log 'INFO' "MSI installer exit code: $($result.ExitCode)"

    if ($result.ExitCode -notin @(0, 3010)) {
        if (Test-Path $msiLog) {
            Write-Fail "MSI install log (last 30 lines): $msiLog"
            $tail = Get-Content $msiLog -Tail 30
            $tail | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkYellow }
            Write-Log 'ERROR' "MSI log tail:`n$($tail -join "`n")"
        }
        throw "Node.js MSI installer exited with code $($result.ExitCode). See log: $msiLog"
    }

    # Refresh PATH in current session
    $env:PATH = [System.Environment]::GetEnvironmentVariable('PATH', 'Machine') + ';' +
                [System.Environment]::GetEnvironmentVariable('PATH', 'User')

    Write-OK "Node.js v${NODE_REQUIRED_VERSION} installed successfully."

    try {
        $nodeVer = & node --version 2>&1
        Write-OK "Verified: node $nodeVer"
        Write-Log 'INFO' "node --version output: $nodeVer"
    } catch {
        Write-Step 'node not in current PATH yet — will be available after shell restart.'
        Write-Log 'INFO' 'node binary not in current session PATH; will be available after restart.'
    }
}

# ─────────────────────────────────────────────
#  2. GitHub Desktop
# ─────────────────────────────────────────────
function Install-GitHubDesktop {
    Write-Header 'GitHub Desktop'

    # Always resolve latest version first so we can compare
    Write-Step 'Resolving latest GitHub Desktop release from GitHub API ...'
    Write-Log 'INFO' "Querying: $GITHUB_DESKTOP_API_URL"
    try {
        $response   = Invoke-RestMethod -Uri $GITHUB_DESKTOP_API_URL `
                          -Headers @{ 'User-Agent' = 'DevSetup-Script' } `
                          -UseBasicParsing
        $asset      = $response.assets | Where-Object { $_.name -match 'GitHubDesktopSetup-x64\.exe$' } |
                          Select-Object -First 1
        if (-not $asset) { throw 'No GitHubDesktopSetup-x64.exe asset found in the latest release.' }
        $ghdUrl      = $asset.browser_download_url
        # tag_name is like "release-3.5.6" — strip prefix for semver compare
        $latestVersion = $response.tag_name -replace '^release-', ''
        Write-OK "Latest GitHub Desktop: $($response.tag_name) ($latestVersion)"
        Write-Log 'INFO' "GitHub Desktop latest  : $latestVersion"
        Write-Log 'INFO' "GitHub Desktop URL     : $ghdUrl"
    } catch {
        throw "Failed to resolve GitHub Desktop download URL: $_"
    }

    $installedRaw = Get-InstalledVersion -NamePattern 'GitHub Desktop'
    if ($installedRaw) {
        $installed = $installedRaw.TrimStart('v')
        $cmp = Compare-SemVer -a $installed -b $latestVersion
        Write-Log 'INFO' "Installed: $installed | Latest: $latestVersion | Compare: $cmp"
        if ($cmp -ge 0) {
            Write-Skip "GitHub Desktop $installed is already at the latest version. Skipping."
            return
        }
        Write-Step "GitHub Desktop $installed is older than $latestVersion. Upgrading..."
    } else {
        Write-Step "GitHub Desktop not found. Installing $latestVersion ..."
    }

    Ensure-TempDir
    $exePath = Join-Path $TempDir $asset.name
    Download-File -Url $ghdUrl -Destination $exePath -Label "GitHub Desktop $latestVersion"

    Write-Step 'Running GitHub Desktop installer (silent) ...'
    Write-Log 'INFO' "Installer path: $exePath"

    # Squirrel handles both fresh install and in-place upgrade with --silent
    $result = Start-Process -FilePath $exePath -ArgumentList '--silent' -Wait -PassThru

    Write-Log 'INFO' "GitHub Desktop installer exit code: $($result.ExitCode)"

    if ($result.ExitCode -notin @(0, 1)) {
        throw "GitHub Desktop installer exited with code $($result.ExitCode)"
    }

    Write-OK "GitHub Desktop $latestVersion installed successfully."
}

# ─────────────────────────────────────────────
#  3. Visual Studio Code
# ─────────────────────────────────────────────
function Install-VSCode {
    Write-Header 'Visual Studio Code'

    # Resolve latest stable version number from Microsoft API
    Write-Step 'Resolving latest VS Code stable version ...'
    try {
        $releases      = Invoke-RestMethod -Uri 'https://update.code.visualstudio.com/api/releases/stable' `
                             -Headers @{ 'User-Agent' = 'DevSetup-Script' } `
                             -UseBasicParsing
        $latestVersion = $releases[0]
        Write-OK "Latest VS Code: $latestVersion"
        Write-Log 'INFO' "VS Code latest version: $latestVersion"
    } catch {
        throw "Failed to resolve VS Code latest version: $_"
    }

    $installedRaw = Get-InstalledVersion -NamePattern 'Visual Studio Code'
    if ($installedRaw) {
        $installed = $installedRaw.TrimStart('v')
        $cmp = Compare-SemVer -a $installed -b $latestVersion
        Write-Log 'INFO' "Installed: $installed | Latest: $latestVersion | Compare: $cmp"
        if ($cmp -ge 0) {
            Write-Skip "VS Code $installed is already at the latest version. Skipping."
            return
        }
        Write-Step "VS Code $installed is older than $latestVersion. Upgrading..."
    } else {
        Write-Step "VS Code not found. Installing $latestVersion ..."
    }

    Ensure-TempDir
    $exePath = Join-Path $TempDir 'VSCodeSetup-x64.exe'
    Download-File -Url $VSCODE_URL -Destination $exePath -Label "VS Code $latestVersion"

    Write-Step 'Running VS Code installer (silent) ...'
    Write-Log 'INFO' "Installer path: $exePath"

    # Inno Setup handles in-place upgrade silently
    $result = Start-Process -FilePath $exePath `
        -ArgumentList '/verysilent /suppressmsgboxes /mergetasks=!runcode,addcontextmenufiles,addcontextmenufolders,associatewithfiles,addtopath' `
        -Wait -PassThru

    Write-Log 'INFO' "VS Code installer exit code: $($result.ExitCode)"

    if ($result.ExitCode -notin @(0, 3010)) {
        throw "VS Code installer exited with code $($result.ExitCode)"
    }

    Write-OK "VS Code $latestVersion installed successfully."
}

# ─────────────────────────────────────────────
#  4. Git for Windows
# ─────────────────────────────────────────────
function Install-Git {
    Write-Header 'Git for Windows'

    # Always resolve latest version first so we can compare
    Write-Step 'Resolving latest Git for Windows release from GitHub API ...'
    Write-Log 'INFO' "Querying: $GIT_API_URL"
    try {
        $response   = Invoke-RestMethod -Uri $GIT_API_URL `
                          -Headers @{ 'User-Agent' = 'DevSetup-Script' } `
                          -UseBasicParsing
        $asset      = $response.assets | Where-Object { $_.name -match '^Git-[\d\.]+-64-bit\.exe$' } |
                          Select-Object -First 1
        if (-not $asset) { throw 'No 64-bit .exe asset found in the latest release.' }
        $gitUrl      = $asset.browser_download_url
        # tag like "v2.53.0.windows.2" → "2.53.0.2" for registry compare
        $latestVersion = $response.tag_name -replace '^v', '' -replace '\.windows\.', '.'
        Write-OK "Latest Git for Windows: $($response.tag_name) ($latestVersion)"
        Write-Log 'INFO' "Git latest version : $latestVersion"
        Write-Log 'INFO' "Git download URL   : $gitUrl"
    } catch {
        throw "Failed to resolve Git for Windows download URL: $_"
    }

    $installedRaw = Get-InstalledVersion -NamePattern '^Git\b'
    if ($installedRaw) {
        $installed = $installedRaw.TrimStart('v')
        $cmp = Compare-SemVer -a $installed -b $latestVersion
        Write-Log 'INFO' "Installed: $installed | Latest: $latestVersion | Compare: $cmp"
        if ($cmp -ge 0) {
            Write-Skip "Git $installed is already at the latest version. Skipping."
            return
        }
        Write-Step "Git $installed is older than $latestVersion. Upgrading..."
    } else {
        Write-Step "Git not found. Installing $latestVersion ..."
    }

    Ensure-TempDir
    $exePath = Join-Path $TempDir $asset.name
    Download-File -Url $gitUrl -Destination $exePath -Label "Git for Windows $latestVersion"

    Write-Step 'Running Git installer (silent) ...'
    Write-Log 'INFO' "Installer path: $exePath"

    # Git for Windows (Inno Setup) supports silent in-place upgrade with same flags
    $result = Start-Process -FilePath $exePath `
        -ArgumentList '/VERYSILENT /NORESTART /NOCANCEL /SP- /COMPONENTS="icons,ext\reg\shellhere,assoc,assoc_sh" /o:PathOption=Cmd' `
        -Wait -PassThru

    Write-Log 'INFO' "Git installer exit code: $($result.ExitCode)"

    if ($result.ExitCode -notin @(0, 3010)) {
        throw "Git installer exited with code $($result.ExitCode)"
    }

    # Refresh PATH in current session
    $env:PATH = [System.Environment]::GetEnvironmentVariable('PATH', 'Machine') + ';' +
                [System.Environment]::GetEnvironmentVariable('PATH', 'User')

    Write-OK "Git $latestVersion installed successfully."

    try {
        $gitVer = & git --version 2>&1
        Write-OK "Verified: $gitVer"
        Write-Log 'INFO' "git --version output: $gitVer"
    } catch {
        Write-Step 'git not in current PATH yet — will be available after shell restart.'
        Write-Log 'INFO' 'git binary not in current session PATH; will be available after restart.'
    }
}

# ─────────────────────────────────────────────
#  5. Claude Code
# ─────────────────────────────────────────────
function Install-ClaudeCode {
    Write-Header 'Claude Code'

    # Check if already installed — claude can be in PATH or any of the known install locations
    $claudeExe = Get-Command 'claude' -ErrorAction SilentlyContinue
    if (-not $claudeExe) {
        $knownPaths = @(
            (Join-Path $env:USERPROFILE '.local\bin\claude.exe'),   # bootstrap default (Windows)
            (Join-Path $env:USERPROFILE '.claude\claude.exe'),       # legacy location
            (Join-Path $env:LOCALAPPDATA 'Programs\claude\claude.exe')
        )
        foreach ($p in $knownPaths) {
            if (Test-Path $p) {
                $claudeExe = $p
                Write-Log 'INFO' "Claude Code found at: $p"
                break
            }
        }
    }

    if ($claudeExe) {
        try {
            $claudeVer = & claude --version 2>&1
            Write-Skip "Claude Code is already installed ($claudeVer). Skipping."
            Write-Log 'SKIP' "Claude Code already present: $claudeVer"
        } catch {
            Write-Skip 'Claude Code binary found. Skipping.'
            Write-Log 'SKIP' 'Claude Code binary found at known location.'
        }
        return
    }

    Write-Step 'Installing Claude Code via official bootstrap script ...'
    Write-Log 'INFO' 'Source: https://claude.ai/install.ps1'

    try {
        # Run the official Anthropic install script (same as: irm https://claude.ai/install.ps1 | iex)
        # We invoke it explicitly so errors are captured and logged
        $installScript = Invoke-RestMethod -Uri 'https://claude.ai/install.ps1' `
                             -Headers @{ 'User-Agent' = 'DevSetup-Script' }
        Invoke-Expression $installScript
    } catch {
        throw "Claude Code installation failed: $_"
    }

    # Refresh PATH so claude.exe is available in current session
    $env:PATH = [System.Environment]::GetEnvironmentVariable('PATH', 'Machine') + ';' +
                [System.Environment]::GetEnvironmentVariable('PATH', 'User') + ';' +
                (Join-Path $env:USERPROFILE '.claude')

    # Verify
    try {
        $claudeVer = & claude --version 2>&1
        Write-OK "Claude Code installed successfully. Version: $claudeVer"
        Write-Log 'INFO' "claude --version output: $claudeVer"
    } catch {
        # Binary may need a new shell session to appear in PATH
        Write-OK 'Claude Code installed. Run "claude --version" in a new terminal to verify.'
        Write-Log 'INFO' 'claude binary not in current session PATH; will be available after restart.'
    }
}

# ─────────────────────────────────────────────
#  Cleanup
# ─────────────────────────────────────────────
function Remove-TempFiles {
    Write-Header 'Cleanup'
    if (Test-Path $TempDir) {
        Write-Step "Removing temp directory: $TempDir"
        Remove-Item -Path $TempDir -Recurse -Force -ErrorAction SilentlyContinue
        Write-OK 'Temp files removed.'
        Write-Log 'INFO' "Temp directory removed: $TempDir"
    }
}

# ─────────────────────────────────────────────
#  Entry point
# ─────────────────────────────────────────────
function Main {
    Initialize-Log

    Write-Header 'Azure VM Dev Tools Setup'
    Write-Host "  Date    : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    Write-Host "  Host    : $env:COMPUTERNAME"
    Write-Host "  User    : $env:USERNAME"
    Write-Host "  Log     : $LogFile" -ForegroundColor Cyan

    Write-Log 'INFO' "Script started. TempDir: $TempDir"

    $errors = @()

    try { Install-NodeJS        } catch { $errors += "Node.js: $_"        ; Write-Fail $_ }
    try { Install-Git           } catch { $errors += "Git: $_"            ; Write-Fail $_ }
    try { Install-GitHubDesktop } catch { $errors += "GitHub Desktop: $_" ; Write-Fail $_ }
    try { Install-VSCode        } catch { $errors += "VS Code: $_"        ; Write-Fail $_ }
    try { Install-ClaudeCode    } catch { $errors += "Claude Code: $_"    ; Write-Fail $_ }

    Remove-TempFiles

    Write-Header 'Summary'
    if ($errors.Count -eq 0) {
        Write-OK 'All tools processed successfully.'
        Write-Log 'OK' 'All tools processed successfully. Script completed.'
    } else {
        Write-Fail "$($errors.Count) installation(s) failed:"
        $errors | ForEach-Object { Write-Fail "  - $_" }
        Write-Log 'ERROR' "Script completed with $($errors.Count) failure(s):"
        $errors | ForEach-Object { Write-Log 'ERROR' "  - $_" }
        exit 1
    }

    Write-Host ''
    Write-Host "  Full log saved to: $LogFile" -ForegroundColor Cyan
}

Main
