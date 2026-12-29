# strata-fallback.ps1 — V2: incremental log monitoring, real failure detection, multi-level fallback
# Usage: strata-fallback.ps1 -Fallback <model> | -Status | -Watch | -Reset
#        strata-fallback.ps1 -Watch           (incremental: reads only new log bytes)
#        strata-fallback.ps1 -Fallback glimmer (register fallback, or add to hierarchy)
#        strata-fallback.ps1 -Status          (show live model + fallback hierarchy)
#        strata-fallback.ps1 -Reset          (clear state, retry count, attempted models)

param(
    [string]$Fallback,
    [switch]$Status,
    [switch]$Watch,
    [switch]$Reset
)

$HermesDir  = Join-Path $env:LOCALAPPDATA "hermes"
$LogFile    = Join-Path $HermesDir "logs\agent.log"
$StateFile  = Join-Path $HermesDir "fallback-state.json"
$ConfigFile = Join-Path $HermesDir "fallback-config.json"
$EventsFile = Join-Path $HermesDir "fallback-events.log"
$SwitchScript = Join-Path $env:LOCALAPPDATA "Strata\terminal\current\bin\strata-direct.ps1"

function Write-Event {
    param([string]$Kind, [string]$Detail = "")
    $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "$stamp | $Kind | $Detail"
    if ($EventsFile) {
        try {
            Add-Content -Path $EventsFile -Value $line -Encoding UTF8
        } catch {}
    }
    Write-Host $line
}

function Get-Config {
    if (Test-Path $ConfigFile) {
        try { return Get-Content $ConfigFile -Raw | ConvertFrom-Json } catch {}
    }
    return [PSCustomObject]@{
        primary_model = "qwen4-35b-a3b-gsq-rco-iq3_xxs-abliterated"
        fallback_models = @("glimmer-gsq-rco-chips-iq3_xxs")
        bidirectional = $true
        enabled = $true
        max_retries = 3
        sensitivity = 4
        strata_port = 8080
        context = "128k"
        vision = "on"
    }
}

function Get-State {
    if (Test-Path $StateFile) {
        try { return Get-Content $StateFile -Raw | ConvertFrom-Json } catch {}
    }
    return [PSCustomObject]@{
        fallback = $null
        fallback_family = $null
        quantization_name = $null
        fail_count = 0
        last_tool = $null
        attempted_models = @()
        retry_count = 0
        byte_offset = 0
        last_seen_line = ""
    }
}

function Set-State {
    param($State)
    $json = $State | ConvertTo-Json -Depth 3
    Set-Content -Path $StateFile -Value $json -Encoding UTF8
}

function Resolve-Model {
    # Resolve alias/full name/quantization name to model_name + family + quantization_name
    param([string]$ModelInput)
    $matches = @()
    foreach ($file in (Get-ChildItem "$env:LOCALAPPDATA\Strata\install" -Filter "*.json")) {
        try {
            $json = Get-Content $file.FullName | ConvertFrom-Json
            if (-not $json.model_name) { continue }
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
            if ($json.model_name -eq $ModelInput -or $json.family -eq $ModelInput -or $stem -eq $ModelInput -or $json.model_name -like "$ModelInput-*") {
                $matches += $json
            }
        } catch {}
    }
    if ($matches.Count -eq 0) { return $null }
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
    return [PSCustomObject]@{ model_name = $resolved.model_name; family = $family; quantization_name = $quant; port = $resolved.port }
}

function Get-ModelParams {
    param([string]$ModelName, $Config)
    $ctx = "128k"; $vis = "on"; $port = 8080
    if ($Config.model_params -and $Config.model_params.$ModelName) {
        $p = $Config.model_params.$ModelName
        if ($p.context) { $ctx = $p.context }
        if ($p.vision) { $vis = $p.vision }
        if ($p.port) { $port = $p.port }
    } elseif ($Config.context) { $ctx = $Config.context }
    if ($Config.vision) { $vis = $Config.vision }
    if ($Config.strata_port) { $port = $Config.strata_port }
    return [PSCustomObject]@{ context = $ctx; vision = $vis; port = $port }
}

function Switch-ToModel {
    param([string]$ModelName, $Config, [string]$Reason)
    $resolved = Resolve-Model $ModelName
    if (-not $resolved) {
        Write-Event "SWITCH_FAILED" "Unknown model: $ModelName"
        return $false
    }
    $params = Get-ModelParams $ModelName $Config
    Write-Event "SWITCH_REQUESTED" "model=$($resolved.model_name) family=$($resolved.family) quant=$($resolved.quantization_name) reason=$Reason"
    $out = Invoke-Expression "& '$SwitchScript' launch --model '$resolved.quantization_name' --family '$resolved.family' --context '$params.context' --vision '$params.vision' --tune skip --access local --port $($params.port) --restart --no-tui --yes" 2>&1
    $ok = ($LASTEXITCODE -eq 0)
    if ($ok) {
        Write-Event "SWITCH_CONFIRMED" "model=$($resolved.model_name)"
        return $true
    } else {
        Write-Event "SWITCH_FAILED" "model=$($resolved.model_name) exit=$LASTEXITCODE out=$out"
        return $false
    }
}

# --- -Fallback <model>: register fallback (adds to hierarchy if not present) ---
if ($Fallback) {
    $resolved = Resolve-Model $Fallback
    if (-not $resolved) {
        Write-Host "ERROR: '$Fallback' is not an installed model." -ForegroundColor Red
        exit 1
    }
    Write-Host "Resolved '$Fallback' -> '$($resolved.model_name)' (family: $($resolved.family), quantization: $($resolved.quantization_name))"

    $config = Get-Config
    $hierarchy = @()
    if ($config.fallback_models) { $hierarchy = @($config.fallback_models) }
    if ($resolved.model_name -notin $hierarchy) {
        $hierarchy += $resolved.model_name
    }
    # Save config with hierarchy
    $config | Add-Member -NotePropertyName 'fallback_models' -NotePropertyValue $hierarchy -Force
    $primaryVal = if ($config.primary_model) { $config.primary_model } else { $resolved.model_name }
    $config | Add-Member -NotePropertyName 'primary_model' -NotePropertyValue $primaryVal -Force
    Set-Content -Path $ConfigFile -Value ($config | ConvertTo-Json -Depth 3) -Encoding UTF8

    $state = Get-State
    $state | Add-Member -NotePropertyName 'fallback' -NotePropertyValue $resolved.model_name -Force
    $state | Add-Member -NotePropertyName 'fallback_family' -NotePropertyValue $resolved.family -Force
    $state | Add-Member -NotePropertyName 'quantization_name' -NotePropertyValue $resolved.quantization_name -Force
    $state | Add-Member -NotePropertyName 'fail_count' -NotePropertyValue 0 -Force
    $state | Add-Member -NotePropertyName 'retry_count' -NotePropertyValue 0 -Force
    $state | Add-Member -NotePropertyName 'attempted_models' -NotePropertyValue @() -Force
    $state | Add-Member -NotePropertyName 'last_tool' -NotePropertyValue $null -Force
    Set-State $state
    Write-Host "Fallback registered: $($resolved.model_name) (hierarchy: $($hierarchy -join ' -> '))"
    exit 0
}

# --- -Status: live model, hierarchy, state ---
if ($Status) {
    $config = Get-Config
    $live = $null
    try {
        $live = (Invoke-RestMethod -Uri "http://127.0.0.1:$($config.strata_port)/v1/models" -TimeoutSec 3).data[0].id
    } catch {}
    $state = Get-State
    Write-Host "Live model: $(if ($live) { $live } else { 'unknown' })"
    Write-Host "Primary: $($config.primary_model)"
    Write-Host "Fallback hierarchy: $(($config.fallback_models -join ' -> '))"
    Write-Host "Bidirectional: $($config.bidirectional) | Enabled: $($config.enabled) | Max retries: $($config.max_retries)"
    Write-Host "Sensitivity (repeats): $($config.sensitivity)"
    Write-Host "State: fail_count=$($state.fail_count) retry_count=$($state.retry_count) attempted=$($state.attempted_models -join ',')"
    exit 0
}

# --- -Reset: clear state ---
if ($Reset) {
    $state = Get-State
    $state.fail_count = 0
    $state.retry_count = 0
    $state.attempted_models = @()
    $state.last_tool = $null
    $state.byte_offset = 0
    Set-State $state
    Write-Event "RESET" "State cleared"
    Write-Host "State reset."
    exit 0
}

# --- -Watch: incremental log monitoring ---
if ($Watch) {
    $config = Get-Config
    if (-not $config.enabled) {
        Write-Host "Fallback disabled in config. Run -Watch after enabling."
        exit 1
    }
    if (-not $config.fallback_models -or $config.fallback_models.Count -eq 0) {
        Write-Host "No fallback models in config. Run -Fallback <model> first."
        exit 1
    }

    $state = Get-State
    $byteOffset = 0
    $buffer = ""
    $lastTool = $null
    $repeatCount = 0
    $lastLine = ""

    # Start at end of existing log — skip history, only process new entries
    if (Test-Path $LogFile) {
        try { $byteOffset = (Get-Item $LogFile).Length } catch {}
    }

    Write-Host "Watcher started. Monitoring $LogFile incrementally (byte offset)."

    while ($true) {
        if (-not (Test-Path $LogFile)) {
            Start-Sleep -Seconds 2
            continue
        }
        try {
            $info = Get-Item $LogFile
            $length = $info.Length
            if ($length -lt $byteOffset) {
                # Truncation / rotation: reset offset
                $byteOffset = 0
                $buffer = ""
                $lastLine = ""
                $lastTool = $null
                $repeatCount = 0
            }
            if ($length -eq $byteOffset) {
                Start-Sleep -Milliseconds 500
                continue
            }
            # Read only new bytes
            $stream = [System.IO.File]::Open($LogFile, 'Open', 'Read', 'ReadWrite')
            $stream.Seek($byteOffset, 'Begin')
            $remaining = $length - $byteOffset
            $buf = New-Object byte[] $remaining
            $stream.Read($buf, 0, $remaining)
            $stream.Close()
            $newText = [System.Text.Encoding]::UTF8.GetString($buf)
            $byteOffset = $length

            # Append to buffer and process complete lines only
            $buffer += $newText
            while ($buffer.Contains("`n")) {
                $idx = $buffer.IndexOf("`n")
                $line = $buffer.Substring(0, $idx).Trim()
                $buffer = $buffer.Substring($idx + 1)
                if ($line -eq $lastLine) { continue }  # duplicate line guard
                $lastLine = $line

                # Tool completion lines
                if ($line -match 'agent\.tool_executor: tool (\w+) completed') {
                    $tool = $matches[1]
                    if ($tool -eq $lastTool) {
                        $repeatCount++
                        if ($repeatCount -ge $config.sensitivity) {
                            # Real failure: repeated same tool without progress
                            Write-Event "FAILURE_DETECTED" "tool=$($tool) repeated=$($repeatCount)"
                            $repeatCount = 0
                            $lastTool = $null

                            # Pick next model in hierarchy (skip attempted)
                            $nextModel = $null
                            foreach ($m in $config.fallback_models) {
                                if ($m -notin $state.attempted_models) { $nextModel = $m; break }
                            }
                            if (-not $nextModel) {
                                # All fallbacks tried — bidirectional: return to primary
                                if ($config.bidirectional -and $config.primary_model -notin $state.attempted_models) {
                                    $nextModel = $config.primary_model
                                } else {
                                    Write-Event "RECOVERY_FAILED" "All models attempted, max_retries=$($config.max_retries)"
                                    $state.retry_count = 0
                                    $state.attempted_models = @()
                                    Set-State $state
                                    break
                                }
                            }
                            if ($state.retry_count -ge $config.max_retries) {
                                Write-Event "RECOVERY_FAILED" "Max retries reached"
                                $state.retry_count = 0
                                $state.attempted_models = @()
                                Set-State $state
                                break
                            }
                            $state.retry_count++
                            $state.attempted_models += $nextModel
                            Set-State $state
                            $ok = Switch-ToModel $nextModel $config "failure: tool=$tool repeated"
                            if ($ok) {
                                Write-Event "RETRY_STARTED" "model=$($nextModel) attempt=$($state.retry_count)"
                            } else {
                                Write-Event "RECOVERY_FAILED" "Switch failed for $($nextModel)"
                            }
                        }
                    } else {
                        $lastTool = $tool
                        $repeatCount = 1
                    }
                }
                # ERROR / WARNING lines — real failure signals
                elseif ($line -match '(?i)ERROR|WARNING') {
                    Write-Event "FAILURE_DETECTED" "log=$($line)"
                    # Same fallback logic, but only on ERROR (not WARNING)
                    if ($line -match '(?i)ERROR') {
                        $nextModel = $null
                        foreach ($m in $config.fallback_models) {
                            if ($m -notin $state.attempted_models) { $nextModel = $m; break }
                        }
                        if ($nextModel) {
                            $state.retry_count++
                            $state.attempted_models += $nextModel
                            Set-State $state
                            Switch-ToModel $nextModel $config "log error"
                        }
                    }
                }
                # API call latency spike — possible model struggle
                elseif ($line -match 'API call.*latency=(\d+\.\d+)s') {
                    $lat = [double]$matches[1]
                    if ($lat -gt 300) {
                        Write-Event "FAILURE_DETECTED" "latency=$($lat) s"
                    }
                }
            }
        } catch {
            Start-Sleep -Seconds 2
        }
    }
}

Write-Host "Usage: strata-fallback.ps1 -Fallback <model> | -Status | -Watch | -Reset"
