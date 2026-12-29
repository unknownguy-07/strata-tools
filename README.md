# Strata Tools

Portable model-switching and auto-fallback tools for [Strata](https://github.com/nousresearch/strata) + [Hermes Agent](https://hermes-agent.nousresearch.com).

## What they do

| Tool | Purpose |
|------|---------|
| `strata-switch.ps1` | Switch the live Strata model from OUTSIDE Hermes, so Hermes survives the unload→load. Accepts aliases (`glimmer`, `qwen4`), full names, or quantization names — auto-resolved from your installed models. |
| `strata-fallback.ps1` | Watches Hermes's agent log for loops (same tool 3× in a row). On detection, auto-switches to the registered fallback model. Supports `-Fallback`, `-Status`, `-Watch`, `-Reset`. |
| `strata-fallback-manager.exe` / `.ps1` | GUI picker: choose primary + fallback models from all installed Strata models, with bidirectional fallback toggle (if fallback fails → return to primary). Saves config to `%LOCALAPPDATA%\hermes\fallback-config.json`. |

## Why

Hermes runs ON a Strata model. If Hermes triggers a switch itself, the model it's running on gets unloaded mid-turn and Hermes dies. These scripts do the switch from outside, so Hermes (or any remote shell) can call them and survive.

## Portability

No hardcoded paths or usernames. All tools:
- Read `%LOCALAPPDATA%\Strata\install\*.json` for model names, families, and ports
- Use `$env:LOCALAPPDATA` for all file locations
- Auto-detect the `strata-direct.ps1` wrapper via the `current` junction (updates automatically when Strata updates)

Drop these files anywhere on any Windows machine with Strata + Hermes installed — they just work.

## Usage

### Switch models
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File strata-switch.ps1 glimmer
powershell -NoProfile -ExecutionPolicy Bypass -File strata-switch.ps1 qwen4
```

### Register a fallback
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File strata-fallback.ps1 -Fallback glimmer
```

### Start the watcher (auto-swaps on loop)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File strata-fallback.ps1 -Watch
```

### Check status
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File strata-fallback.ps1 -Status
```

### Reset failure count
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File strata-fallback.ps1 -Reset
```

## GUI download

Download `strata-fallback-manager.exe` from this repo — double-click to open the picker. Select primary + fallback models, enable bidirectional fallback if desired, click Save.

## License

MIT
