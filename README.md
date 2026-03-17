# Azure VM Dev Tools Setup

A production-ready PowerShell script to automate developer tooling setup on fresh Azure Windows VMs. Idempotent — safe to run multiple times.

## Tools Installed

| Tool | Version | Upgrade Policy |
|---|---|---|
| [Node.js](https://nodejs.org) | `22.22.1` (exact) | Auto-uninstalls wrong version, installs correct one |
| [Git for Windows](https://gitforwindows.org) | Latest | Auto-upgrades if older version found |
| [GitHub Desktop](https://desktop.github.com) | Latest | Auto-upgrades if older version found |
| [Visual Studio Code](https://code.visualstudio.com) | Latest | Auto-upgrades if older version found |
| [Claude Code](https://claude.ai/product/claude-code) | Latest | Skips if already installed |

## Requirements

- Windows 10 / 11 / Server 2022 (64-bit)
- PowerShell 5.1 or later
- Run as **Administrator**
- Internet access

## Usage

### Option 1 — Run locally

```powershell
# Right-click PowerShell → Run as Administrator
.\Setup-DevTools.ps1
```

### Option 2 — Run directly from GitHub (Azure VM bootstrap)

```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force
iex (iwr 'https://raw.githubusercontent.com/rajeshalda/azure-vm-dev-setup/main/Setup-DevTools.ps1' -UseBasicParsing).Content
```

### Option 3 — Azure Custom Script Extension

```json
"commandToExecute": "powershell -ExecutionPolicy Bypass -File Setup-DevTools.ps1"
```

## Behavior

| Scenario | Action |
|---|---|
| Tool not installed | Downloads and installs silently |
| Tool already at correct/latest version | Skips |
| Node.js wrong version (older or newer) | Uninstalls existing, installs `22.22.1` |
| Git / VS Code / GitHub Desktop older than latest | Upgrades in-place silently |

## Logs

Every run creates a timestamped log file:

```
C:\Logs\DevToolsSetup\setup-<yyyyMMdd-HHmmss>.log
C:\Logs\DevToolsSetup\node-msi-install.log
```

Sample log output:

```
[2026-03-17 11:31:42] [SKIP] Node.js 22.22.1 is already installed and matches the required version.
[2026-03-17 11:31:42] [SKIP] Git 2.53.0.2 is already at the latest version. Skipping.
[2026-03-17 11:31:42] [SKIP] GitHub Desktop 3.5.6 is already at the latest version. Skipping.
[2026-03-17 11:31:43] [STEP] VS Code 1.110.1 is older than 1.111.0. Upgrading...
[2026-03-17 11:32:10] [OK]   VS Code 1.111.0 installed successfully.
[2026-03-17 11:32:10] [SKIP] Claude Code binary found at known location.
[2026-03-17 11:32:10] [OK]   All tools processed successfully.
```

## Notes

- Node.js version is **pinned to `22.22.1`** — update `$NODE_REQUIRED_VERSION` in the script to change it
- Git, GitHub Desktop, and VS Code versions are resolved dynamically from their official APIs at runtime — always installs the true latest
- Claude Code uses the official Anthropic bootstrap script (`https://claude.ai/install.ps1`)
- No reboot is forced during installation
