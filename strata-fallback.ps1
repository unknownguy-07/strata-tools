# strata-fallback.ps1 — auto-fallback: if the current model fails twice on the
# same thing, switch to the fallback model and retry. No human needed.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File strata-fallback.ps1 -Fallback <model>
#        powershell -NoProfile -ExecutionPolicy Bypass -File strata-fallback.ps1 -Status
#        powershell -NoProfile -ExecutionPolicy Bypass -File strata-fallback.ps1 -Watch
#        powershell -NoProfile -ExecutionPolicy Bypass -File strata-fallback.ps1 -Reset

param(
    [string]$Fallback,
    [switch]$Status,
    [switch]$Watch,
    [switch]$Reset
)

$ErrorActionPreference = "Stop"
$StateFile = Join-Path $env:LOCALAPPDATA "hermes\fallback-state.json"
$LogFile   = Join-Path $env:LOCALAPPDATA "hermes\logs\agent.log"
$SwitchScript = Join-Path $env:LOCALAPPDATA "Strata\terminal\current\bin\strata-direct.ps1"

function Get-State {
    if (Test-Path $StateFile) {
        return Get-Content $StateFile -Raw | ConvertFrom-Json
    }
    return [PSCustomObject]@{ fallback = $null; fallback_family = $null; fail_count = 0; last_tool = $null }
}

function Set-State {
    param($Obj)
    $Obj | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
}

# --- -Status: show live model + fallback ---
if ($Status) {
    $live = Invoke-Expression "& '$SwitchScript' launch --status" 2>$null
    $state = Get-State
    Write-Host "Live model:  $live"
    Write-Host "Fallback set: $($state.fallback)"
    Write-Host "Fail count:   $($state.fail_count)"
    exit 0
}

# --- -Reset: clear failure count ---
if ($Reset) {
    $state = Get-State
    $state.fail_count = 0
    $state.last_tool = $null
    Set-State $state
    Write-Host "Failure count reset."
    exit 0
}

# --- -Fallback <model>: register the fallback model (resolves alias/full name via install JSONs) ---
if ($Fallback) {
    # Collect all install JSONs matching the input (alias, family, full model_name, or stem)
    $matches = @()
    foreach ($file in (Get-ChildItem "$env:LOCALAPPDATA\Strata\install" -Filter "*.json")) {
        try {
            $json = Get-Content $file.FullName | ConvertFrom-Json
            if (-not $json.model_name) { continue }
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
            if ($json.model_name -eq $Fallback -or $json.family -eq $Fallback -or $stem -eq $Fallback -or $json.model_name -like "$Fallback-*") {
                $matches += $json
            }
        } catch {}
    }
    if ($matches.Count -eq 0) {
        Write-Host "ERROR: '$Fallback' is not an installed model." -ForegroundColor Red
        exit 1
    }
    # Prefer the standard GSQ-RCO quant, then abliterated
    $resolved = $matches | Sort-Object { if ($_.model_name -like '*gsq-rco*') { 0 } elseif ($_.model_name -like '*abliterated*') { 1 } else { 2 } } | Select-Object -First 1
    $resolvedName = $resolved.model_name
    # family: from install JSON if present, else prefix before the quant segment (gsq-rco / ad / ud / aether)
    $resolvedFamily = $resolved.family
    if (-not $resolvedFamily -and $resolvedName -match '^(.+?)-(gsq-rco|ad|ud|aether)-') {
        $resolvedFamily = $matches[1]
    }
    if (-not $resolvedFamily) { $resolvedFamily = ($resolvedName -split '-')[0] }
    # quantization name = model_name minus the family prefix
    $quantName = $resolvedName
    if ($resolvedName -like "$resolvedFamily-*") {
        $quantName = $resolvedName.Substring($resolvedFamily.Length + 1)
    }
    $quantName = $quantName.ToUpper() -replace 'CHIPS', 'CHiPS'
    Write-Host "Resolved '$Fallback' -> '$resolvedName' (family: $resolvedFamily, quantization: $quantName)"

$state = Get-State
    if (-not ($state.PSObject.Properties.Name -contains 'fallback_family')) {
        $state | Add-Member -NotePropertyName 'fallback_family' -NotePropertyValue $null
    }
    if (-not ($state.PSObject.Properties.Name -contains 'quantization_name')) {
        $state | Add-Member -NotePropertyName 'quantization_name' -NotePropertyValue $null
    }
    $state.fallback = $resolvedName
    $state.fallback_family = $resolvedFamily
    $state.quantization_name = $quantName
    $state.fail_count = 0
    $state.last_tool = $null
    Set-State $state
    Write-Host "Fallback registered: $resolvedName (auto-swaps on 2nd failure)"
    exit 0
}

# --- -Watch: poll agent.log for failures; swap on 2nd identical tool ---
if ($Watch) {
    $state = Get-State
    if (-not $state.fallback) {
        Write-Host "No fallback registered. Run: strata-fallback.ps1 -Fallback <model>"
        exit 1
    }
    
    # Use resolved family from state, or fall back to the model_name
    $family = $state.fallback_family
    if (-not $family) { $family = $state.fallback }
    
    # Use quantization name (Strata launch expects this, not the full model_name)
    $launchName = $state.quantization_name
    if (-not $launchName) {
        Write-Host "Warning: No quantization name in state. Run -Fallback again to re-register."
        $launchName = $state.fallback
    }
    
    # Auto-detect port from config or default to 8080
    $port = 8080
    $configFile = Join-Path $env:LOCALAPPDATA "hermes\fallback-config.json"
    if (Test-Path $configFile) {
        try {
            $config = Get-Content $configFile | ConvertFrom-Json
            if ($config.strata_port) { $port = $config.strata_port }
        } catch {}
    }
    
    $lastTool = $null
    $failCount = 0
    while ($true) {
        if (-not (Test-Path $LogFile)) { Start-Sleep -Seconds 5; continue }
        $lines = Get-Content $LogFile -Tail 20
        foreach ($line in $lines) {
            if ($line -match 'tool_executor: tool (\w+)') {
                $tool = $matches[1]
                if ($tool -eq $lastTool) {
                    $failCount++
                    if ($failCount -ge 2) {
                        Write-Host "Loop detected ($tool x3). Switching to $launchName (family: $family, port: $port)..."
                        Invoke-Expression "& '$SwitchScript' launch --model '$launchName' --family '$family' --context 128k --vision on --tune skip --access local --port $port --restart --no-tui --yes"
                        $failCount = 0
                        $lastTool = $null
                    }
                } else {
                    $failCount = 0
                    $lastTool = $tool
                }
            }
        }
        Start-Sleep -Seconds 5
    }
    exit 0
}

Write-Host "Usage: strata-fallback.ps1 -Fallback <model> | -Status | -Watch | -Reset"