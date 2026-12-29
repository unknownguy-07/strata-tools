# strata-switch.ps1 - switch the Strata model WITHOUT going through Hermes.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File strata-switch.ps1 <model>
#   <model> can be an alias ("glimmer", "qwen4"), a full model_name
#   ("glimmer-gsq-rco-chips-iq3_xxs"), or a quantization name ("GSQ-RCO-CHiPS-IQ3_XXS").
# Why: Hermes runs ON a Strata model. If Hermes switches itself, the model
# it runs on is unloaded mid-turn and Hermes dies. This does unload->load
# in one shot from OUTSIDE the model, so Hermes (or any shell) survives.

param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$ModelName
)

$ErrorActionPreference = "Stop"

# --- Find strata-direct.ps1 (portable: follows the "current" junction, else any version folder) ---
$installRoot = Join-Path $env:LOCALAPPDATA "Strata\terminal"
$PS1 = Join-Path $installRoot "current\bin\strata-direct.ps1"
if (-not (Test-Path $PS1)) {
    $candidate = Get-ChildItem $installRoot -Directory | Select-Object -First 1
    if ($candidate) { $PS1 = Join-Path $candidate.FullName "bin\strata-direct.ps1" }
}
if (-not (Test-Path $PS1)) {
    Write-Host "ERROR: strata-direct.ps1 not found under $installRoot" -ForegroundColor Red
    exit 1
}

# --- Resolve the input to a real installed model (reads Strata's install JSONs) ---
$matches = @()
foreach ($file in (Get-ChildItem (Join-Path $env:LOCALAPPDATA "Strata\install") -Filter "*.json")) {
    try {
        $json = Get-Content $file.FullName | ConvertFrom-Json
        if (-not $json.model_name) { continue }
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
        if ($json.model_name -eq $ModelName -or $json.family -eq $ModelName -or $stem -eq $ModelName -or $json.model_name -like "$ModelName-*") {
            $matches += $json
        }
    } catch {}
}
if ($matches.Count -eq 0) {
    Write-Host "ERROR: '$ModelName' is not an installed model. Installed models:" -ForegroundColor Red
    foreach ($file in (Get-ChildItem (Join-Path $env:LOCALAPPDATA "Strata\install") -Filter "*.json")) {
        try { Write-Host "  - $(($file | ConvertFrom-Json).model_name)" } catch {}
    }
    exit 1
}
# Prefer the standard GSQ-RCO quant, then abliterated
$resolved = $matches | Sort-Object { if ($_.model_name -like '*gsq-rco*') { 0 } elseif ($_.model_name -like '*abliterated*') { 1 } else { 2 } } | Select-Object -First 1

# family: from install JSON if present, else prefix before the quant segment (gsq-rco / ad / ud / aether)
$family = $resolved.family
if (-not $family -and $resolved.model_name -match '^(.+?)-(gsq-rco|ad|ud|aether)-') {
    $family = $matches[1]
}
if (-not $family) { $family = ($resolved.model_name -split '-')[0] }

# quantization name = model_name minus the family prefix, e.g.
#   glimmer-gsq-rco-chips-iq3_xxs  (family glimmer)        -> GSQ-RCO-CHiPS-IQ3_XXS
#   qwen4-35b-a3b-gsq-rco-iq3_xxs-abliterated (family qwen4-35b-a3b) -> GSQ-RCO-IQ3_XXS-ABLITERATED
$quantName = $resolved.model_name
if ($resolved.model_name -like "$family-*") {
    $quantName = $resolved.model_name.Substring($family.Length + 1)
}
$quantName = $quantName.ToUpper() -replace 'CHIPS', 'CHiPS'

$port = if ($resolved.port) { $resolved.port } else { 8080 }

Write-Host "[1/2] Loading $quantName (family: $family, port: $port) ..."
Invoke-Expression "& '$PS1' launch --model '$quantName' --family '$family' --context 128k --vision on --tune skip --access local --port $port --restart --no-tui --yes"

Write-Host "[2/2] Verifying..."
Invoke-Expression "& '$PS1' launch --status"