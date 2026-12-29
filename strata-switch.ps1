# strata-switch.ps1 — switch Strata model safely (per-model context/vision/port from config + install JSON)
# Usage: strata-switch.ps1 <model-alias|family|quantization-name>
#        strata-switch.ps1 glimmer   (launches, verifies load)
#        strata-switch.ps1 qwen4     (launches, verifies load)

param([string]$Model)

$HermesDir  = Join-Path $env:LOCALAPPDATA "hermes"
$ConfigFile = Join-Path $HermesDir "fallback-config.json"
$SwitchScript = Join-Path $env:LOCALAPPDATA "Strata\terminal\current\bin\strata-direct.ps1"

function Get-Config {
    if (Test-Path $ConfigFile) {
        try { return Get-Content $ConfigFile -Raw | ConvertFrom-Json } catch {}
    }
    return [PSCustomObject]@{ strata_port = 8080; context = "128k"; vision = "on"; model_params = $null }
}

if (-not $Model) {
    Write-Host "Usage: strata-switch.ps1 <model-alias|family|quantization-name>"
    exit 1
}

# Resolve to install JSON
$matches = @()
foreach ($file in (Get-ChildItem "$env:LOCALAPPDATA\Strata\install" -Filter "*.json")) {
    try {
        $json = Get-Content $file.FullName | ConvertFrom-Json
        if (-not $json.model_name) { continue }
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
        if ($json.model_name -eq $Model -or $json.family -eq $Model -or $stem -eq $Model -or $json.model_name -like "$Model-*") {
            $matches += $json
        }
    } catch {}
}
if ($matches.Count -eq 0) {
    Write-Host "ERROR: '$Model' is not an installed model. Available:"
    foreach ($f in (Get-ChildItem "$env:LOCALAPPDATA\Strata\install" -Filter "*.json")) {
        try { Write-Host "  $(Get-Content $f.FullName | ConvertFrom-Json | Select-Object -ExpandProperty model_name)" } catch {}
    }
    exit 1
}
$resolved = $matches | Sort-Object { if ($_.model_name -like '*gsq-rco*') { 0 } elseif ($_.model_name -like '*abliterated*') { 1 } else { 2 } } | Select-Object -First 1
$family = $resolved.family
if (-not $family -and $resolved.model_name -match '^(.+?)-(gsq-rco|ad|ud|aether)-') {
    $family = $matches[1]
}
if (-not $family) { $family = ($resolved.model_name -split '-')[0] }
$quant = $resolved.model_name
if ($resolved.model_name -like "$family-*") {
    $quant = $resolved.model_name.Substring($family.Length + 1)
}
$quant = $quant.ToUpper() -replace 'CHIPS', 'CHiPS'

$config = Get-Config
$ctx = "128k"; $vis = "on"; $port = 8080
if ($config.model_params -and $config.model_params.$resolved.model_name) {
    $p = $config.model_params.$resolved.model_name
    if ($p.context) { $ctx = $p.context }
    if ($p.vision)  { $vis = $p.vision }
    if ($p.port)     { $port = $p.port }
} elseif ($config.context) { $ctx = $config.context }
if ($config.vision) { $vis = $config.vision }
if ($config.strata_port) { $port = $config.strata_port }

Write-Host "Switching to: $($resolved.model_name) (family: $family, quant: $quant, context: $ctx, vision: $vis, port: $port)"
$out = Invoke-Expression "& '$SwitchScript' launch --model '$quant' --family '$family' --context '$ctx' --vision '$vis' --tune skip --access local --port $port --restart --no-tui --yes" 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Host "Model loaded: $quant"
    # Verify via API
    try {
        $live = (Invoke-WebRequest -Uri "http://127.0.0.1:$port/v1/models" -TimeoutSec 3).Content | ConvertFrom-Json
        Write-Host "Verified live model: $($live.data[0].id)"
    } catch {}
} else {
    Write-Host "Switch failed: $out"
    exit 1
}
