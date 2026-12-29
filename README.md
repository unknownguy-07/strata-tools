# Strata Tools — V2

Resilient multi-model orchestration and automatic task recovery for local Strata inference + Hermes Agent.

## What it does

- **Incremental log monitoring** — the watcher tracks a byte offset and reads only newly appended log entries (no re-reading the last 20 lines every 5 seconds, no duplicate counting, handles rotation/truncation).
- **Real failure detection** — distinguishes tool repeats, `ERROR` log lines, and latency spikes from normal repetitive workflows. Sensitivity (repeats to trigger) is configurable.
- **Multi-level fallback hierarchy** — Primary → Fallback 1 → Fallback 2, with attempted-model tracking, max retries, and bidirectional return to primary.
- **Task-level recovery** — on genuine failure, switch model, verify load, and let Hermes resume on the next turn (Hermes sessions are app-owned; no restart needed).
- **Safe model switching** — per-model context/vision/port read from `fallback-config.json` and Strata install JSONs. Hermes stays operational.
- **Structured event log** — `fallback-events.log` records task start/completion, failure detection, fallback trigger, model switch request/confirm, retry start/complete, recovery failure — with timestamps.

## Configuration

`%LOCALAPPDATA%\hermes\fallback-config.json`:

```json
{
  "primary_model": "qwen4-35b-a3b-gsq-rco-iq3_xxs-abliterated",
  "fallback_models": [
    "glimmer-gsq-rco-chips-iq3_xxs",
    "nemochonk-gsq-rco-iq3_xxs"
  ],
  "bidirectional": true,
  "enabled": true,
  "max_retries": 3,
  "sensitivity": 4,
  "strata_port": 8080,
  "context": "128k",
  "vision": "on"
}
```

## Tools

| File | Purpose |
|------|---------|
| `strata-fallback.ps1` | `-Fallback <model>` register, `-Status` live state, `-Watch` incremental watcher, `-Reset` clear state |
| `strata-switch.ps1` | Switch to any installed model (alias, family, or quantization name) with per-model params |
| `strata-fallback-manager.ps1` | GUI: hierarchy, retries, sensitivity, bidirectional, live model, event history |
| `strata-fallback-manager.exe` | Compiled GUI |

## Example hierarchy

Primary: Qwen4 35B A3B IQ3 (abliterated) → Fallback 1: Muse Glimmer 1.5 30B IQ3 → Fallback 2: NemoChonk Nano 95B-A7B IQ3

## Known limitations

- Hermes sessions live in the Desktop app's `state.db` — no external API to force a mid-turn retry. Recovery happens on the next turn after a verified model switch.
- Log format has no tool-argument field — detection uses repeat count, `ERROR` lines, and latency thresholds, not argument matching.
- One model loaded at a time on the GPU — switching is sequential.

## Files

- State: `%LOCALAPPDATA%\hermes\fallback-state.json`
- Events: `%LOCALAPPDATA%\hermes\fallback-events.log`
- Log watched: `%LOCALAPPDATA%\hermes\logs\agent.log`
