# Codex App Runner (Windows and Linux)

This repository contains runner scripts that extract a macOS Codex DMG and run the app on Windows or Linux. The runners unpack `app.asar`, patch preload, rebuild native modules for the target OS, and launch with a matching Electron runtime.

This repo does **not** include OpenAI app binaries or DMG assets. You must provide your own DMG and install Codex CLI locally.

## Requirements

### Windows
- Windows 10/11
- Node.js (`node`, `npm`, `npx` in PATH)
- 7-Zip (`7z` in PATH)
- If 7-Zip is missing, `scripts/run.ps1` will try `winget` or a portable fallback
- Codex CLI (`npm i -g @openai/codex`) or `CODEX_CLI_PATH`

### Linux
- Linux x86_64 or arm64
- Node.js (`node`, `npm`, `npx` in PATH)
- `p7zip` (`7z` in PATH)
- Build tools for native modules (for example on Arch: `sudo pacman -S base-devel python`)
- Optional fallback extractor: `dmg2img`
- Codex CLI (`npm i -g @openai/codex`) or `CODEX_CLI_PATH`

## Quick Start
1. Place a DMG in the repository root (default: `Codex.dmg`).
2. Run one of the commands below.

### Windows
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run.ps1
```

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run.ps1 -DmgPath .\Codex.dmg
```

```cmd
run.cmd
```

### Linux
```bash
./scripts/run.sh
```

```bash
./scripts/run.sh --dmg-path ./Codex.dmg
```

```bash
./scripts/run.sh --reuse --no-launch
```



## What The Runners Do
- Extract DMG contents into `work/`
- Unpack and patch the app preload
- Build/copy platform-native modules
- Auto-detect Codex CLI
- Launch Codex (unless `--no-launch` / `-NoLaunch` is used)

## Notes
- This is not an official OpenAI project.
- Do not redistribute OpenAI app binaries or DMG files.
- The Electron version is taken from the app `package.json` to keep ABI compatibility.
- `CODEX_CLI_PATH` overrides CLI auto-detection.

## License
MIT (scripts in this repository)
