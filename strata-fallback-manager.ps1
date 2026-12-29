# strata-fallback-manager.ps1 — V2 GUI: hierarchy, retries, sensitivity, status, history
# GUI for configuring the Strata fallback hierarchy.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$HermesDir  = Join-Path $env:LOCALAPPDATA "hermes"
$ConfigFile = Join-Path $HermesDir "fallback-config.json"
$EventsFile = Join-Path $HermesDir "fallback-events.log"
$StateFile  = Join-Path $HermesDir "fallback-state.json"

function Get-InstalledModels {
    $models = @()
    foreach ($file in (Get-ChildItem "$env:LOCALAPPDATA\Strata\install" -Filter "*.json" | Sort-Object Name)) {
        try {
            $j = Get-Content $file.FullName | ConvertFrom-Json
            if ($j.model_name) { $models += $j.model_name }
        } catch {}
    }
    return $models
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
    }
}

function Get-LiveModel {
    try {
        $cfg = Get-Config
        $port = $cfg.strata_port -or 8080
        $resp = Invoke-WebRequest -Uri "http://127.0.0.1:$port/v1/models" -TimeoutSec 3
        return ($resp.Content | ConvertFrom-Json).data[0].id
    } catch { return "unknown (Strata not running)" }
}

$installed = Get-InstalledModels
$config = Get-Config

# --- Form ---
$form = New-Object Windows.Forms.Form
$form.Text = "Strata Fallback Manager — V2"
$form.Size = New-Object Drawing.Size(700, 560)
$form.StartPosition = "CenterScreen"

# Primary model dropdown
$lblPrimary = New-Object Windows.Forms.Label
$lblPrimary.Text = "Primary model:"
$lblPrimary.Location = New-Object Drawing.Point(20, 20)
$lblPrimary.Size = New-Object Drawing.Size(140, 20)
$form.Controls.Add($lblPrimary)

$cmbPrimary = New-Object Windows.Forms.ComboBox
$cmbPrimary.Location = New-Object Drawing.Point(170, 15)
$cmbPrimary.Size = New-Object Drawing.Size(480, 25)
foreach ($m in $installed) { $cmbPrimary.Items.Add($m) }
$cmbPrimary.SelectedItem = $config.primary_model
$form.Controls.Add($cmbPrimary)

# Fallback hierarchy list (ordered, priority = top first)
$lblFallback = New-Object Windows.Forms.Label
$lblFallback.Text = "Fallback hierarchy (priority order):"
$lblFallback.Location = New-Object Drawing.Point(20, 55)
$lblFallback.Size = New-Object Drawing.Size(260, 20)
$form.Controls.Add($lblFallback)

$lstFallback = New-Object Windows.Forms.ListBox
$lstFallback.Location = New-Object Drawing.Point(20, 80)
$lstFallback.Size = New-Object Drawing.Size(640, 110)
foreach ($m in $config.fallback_models) { $lstFallback.Items.Add($m) }
$form.Controls.Add($lstFallback)

$cmbAddModel = New-Object Windows.Forms.ComboBox
$cmbAddModel.Location = New-Object Drawing.Point(20, 200)
$cmbAddModel.Size = New-Object Drawing.Size(640, 25)
foreach ($m in $installed) { $cmbAddModel.Items.Add($m) }
$form.Controls.Add($cmbAddModel)

$btnAdd = New-Object Windows.Forms.Button
$btnAdd.Text = "Add to hierarchy"
$btnAdd.Location = New-Object Drawing.Point(20, 235)
$btnAdd.Size = New-Object Drawing.Size(140, 30)
$btnAdd.Add_Click({ $lstFallback.Items.Add($cmbAddModel.SelectedItem) })
$form.Controls.Add($btnAdd)

$btnRemove = New-Object Windows.Forms.Button
$btnRemove.Text = "Remove selected"
$btnRemove.Location = New-Object Drawing.Point(170, 235)
$btnRemove.Size = New-Object Drawing.Size(140, 30)
$btnRemove.Add_Click({ $lstFallback.Items.Remove($lstFallback.SelectedItem) })
$form.Controls.Add($btnRemove)

# Max retries
$lblRetries = New-Object Windows.Forms.Label
$lblRetries.Text = "Maximum retries per task:"
$lblRetries.Location = New-Object Drawing.Point(20, 280)
$lblRetries.Size = New-Object Drawing.Size(180, 20)
$form.Controls.Add($lblRetries)

$numRetries = New-Object Windows.Forms.NumericUpDown
$numRetries.Location = New-Object Drawing.Point(210, 275)
$numRetries.Size = New-Object Drawing.Size(80, 25)
$numRetries.Minimum = 1
$numRetries.Maximum = 10
$numRetries.Value = $config.max_retries
$form.Controls.Add($numRetries)

# Sensitivity
$lblSens = New-Object Windows.Forms.Label
$lblSens.Text = "Failure sensitivity (repeats to trigger):"
$lblSens.Location = New-Object Drawing.Point(20, 315)
$lblSens.Size = New-Object Drawing.Size(260, 20)
$form.Controls.Add($lblSens)

$cmbSens = New-Object Windows.Forms.ComboBox
$cmbSens.Location = New-Object Drawing.Point(290, 310)
$cmbSens.Size = New-Object Drawing.Size(80, 25)
$cmbSens.Items.Add("3"); $cmbSens.Items.Add("4"); $cmbSens.Items.Add("5")
$cmbSens.SelectedItem = "$($config.sensitivity)"
$form.Controls.Add($cmbSens)

# Checkboxes
$chkEnabled = New-Object Windows.Forms.CheckBox
$chkEnabled.Text = "Enable automatic recovery"
$chkEnabled.Location = New-Object Drawing.Point(20, 355)
$chkEnabled.Size = New-Object Drawing.Size(200, 20)
$chkEnabled.Checked = $config.enabled
$form.Controls.Add($chkEnabled)

$chkBi = New-Object Windows.Forms.CheckBox
$chkBi.Text = "Bidirectional fallback (fallback can return to primary)"
$chkBi.Location = New-Object Drawing.Point(20, 380)
$chkBi.Size = New-Object Drawing.Size(380, 20)
$chkBi.Checked = $config.bidirectional
$form.Controls.Add($chkBi)

# Status labels
$lblLive = New-Object Windows.Forms.Label
$lblLive.Text = "Live model: $($Get-LiveModel)"
$lblLive.Location = New-Object Drawing.Point(20, 415)
$lblLive.Size = New-Object Drawing.Size(640, 20)
$form.Controls.Add($lblLive)

$lblTask = New-Object Windows.Forms.Label
$lblTask.Text = "Task status: idle"
$lblTask.Location = New-Object Drawing.Point(20, 440)
$lblTask.Size = New-Object Drawing.Size(640, 20)
$form.Controls.Add($lblTask)

# History
$lblHist = New-Object Windows.Forms.Label
$lblHist.Text = "Recent fallback events:"
$lblHist.Location = New-Object Drawing.Point(20, 470)
$lblHist.Size = New-Object Drawing.Size(180, 20)
$form.Controls.Add($lblHist)

$txtHist = New-Object Windows.Forms.TextBox
$txtHist.Location = New-Object Drawing.Point(20, 495)
$txtHist.Size = New-Object Drawing.Size(640, 55)
$txtHist.Multiline = $true
$txtHist.ScrollBars = "Vertical"
$txtHist.ReadOnly = $true
if (Test-Path $EventsFile) {
    $txtHist.Text = (Get-Content $EventsFile -Tail 20) -join "`r`n"
}
$form.Controls.Add($txtHist)

# Save button
$btnSave = New-Object Windows.Forms.Button
$btnSave.Text = "Save Configuration"
$btnSave.Location = New-Object Drawing.Point(20, 520)
$btnSave.Size = New-Object Drawing.Size(160, 30)
$btnSave.Add_Click({
    $hierarchy = @()
    foreach ($item in $lstFallback.Items) { $hierarchy += $item }
    $cfg = [PSCustomObject]@{
        primary_model    = $cmbPrimary.SelectedItem
        fallback_models  = $hierarchy
        bidirectional    = $chkBi.Checked
        enabled         = $chkEnabled.Checked
        max_retries     = [int]$numRetries.Value
        sensitivity     = [int]$cmbSens.SelectedItem
        strata_port     = 8080
    }
    Set-Content -Path $ConfigFile -Value ($cfg | ConvertTo-Json -Depth 3) -Encoding UTF8
    # Reset state when config changes
    if (Test-Path $StateFile) {
        $s = Get-Content $StateFile -Raw | ConvertFrom-Json
        $s.retry_count = 0
        $s.attempted_models = @()
        $s.fail_count = 0
        Set-Content -Path $StateFile -Value ($s | ConvertTo-Json -Depth 3) -Encoding UTF8
    }
    $lblTask.Text = "Task status: config saved — ready"
    $lblLive.Text = "Live model: $($Get-LiveModel)"
    Write-Host "Config saved."
})
$form.Controls.Add($btnSave)

# Refresh status button
$btnRefresh = New-Object Windows.Forms.Button
$btnRefresh.Text = "Refresh status"
$btnRefresh.Location = New-Object Drawing.Point(190, 520)
$btnRefresh.Size = New-Object Drawing.Size(140, 30)
$btnRefresh.Add_Click({
    $lblLive.Text = "Live model: $($Get-LiveModel)"
    if (Test-Path $EventsFile) { $txtHist.Text = (Get-Content $EventsFile -Tail 20) -join "`r`n" }
})
$form.Controls.Add($btnRefresh)

$form.ShowDialog()
