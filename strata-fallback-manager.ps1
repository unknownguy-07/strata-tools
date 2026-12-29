# Strata Fallback Manager - GUI for selecting fallback models (PORTABLE VERSION)
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Auto-detect Strata install directory
$installDir = Join-Path $env:LOCALAPPDATA "Strata\install"

if (!(Test-Path $installDir)) {
    [System.Windows.Forms.MessageBox]::Show("Strata install directory not found at:`n$installDir", "Error")
    exit
}

# Get installed models from Strata install directory
$modelFiles = Get-ChildItem $installDir -Filter "*.json" | Where-Object { $_.Name -notmatch '\.(bak|log)$' }

if ($modelFiles.Count -eq 0) {
    [System.Windows.Forms.MessageBox]::Show("No models found in Strata install directory.", "Error")
    exit
}

# Build model list with friendly names and auto-detected families
$modelList = @()
foreach ($file in $modelFiles) {
    try {
        $json = Get-Content $file.FullName | ConvertFrom-Json
        $modelName = $json.model_name
        if ($modelName) {
            # Auto-detect family from model name patterns
            $family = switch -Regex ($modelName) {
                "^qwen"       { "qwen4-35b-a3b" }
                "^glimmer"    { "glimmer" }
                "^nemochonk"  { "nemochonk" }
                "^mistral"    { "mistral" }
                "^llama"      { "llama" }
                default       { $modelName }
            }
            
            # Extract friendly name from model_name
            $friendlyName = $modelName -replace '-gsq-rco-', ' ' -replace '-iq3_', ' IQ3_' -replace '-iq4_', ' IQ4_' -replace '-ud-', ' UD-' -replace '-ad-', ' AD-' -replace '-chs-', ' CHS-' -replace '_abliterated', ' (Abliterated)' -replace '_', ' '
            
            $modelList += [PSCustomObject]@{
                Name = $modelName
                FriendlyName = $friendlyName
                Family = $family
                File = $file.FullName
            }
        }
    } catch {
        # Skip malformed JSON
    }
}

if ($modelList.Count -eq 0) {
    [System.Windows.Forms.MessageBox]::Show("No valid models found.", "Error")
    exit
}

# Auto-detect Strata port from running processes or config
$strataPort = 8080  # default
try {
    $response = Invoke-RestMethod -Uri "http://127.0.0.1:8080/v1/models" -TimeoutSec 3
    if ($response.data.Count -gt 0) {
        $strataPort = 8080
    }
} catch {
    # Try to detect from strata config or processes
    try {
        $strataProcess = Get-Process -Name "strata" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($strataProcess) {
            # Default to 8080 if we can't detect the actual port
            $strataPort = 8080
        }
    } catch {}
}

# Create main form
$form = New-Object System.Windows.Forms.Form
$form.Text = "Strata Fallback Manager"
$form.Size = New-Object System.Drawing.Size(650, 600)
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox = $false

# Add labels and dropdowns
$label1 = New-Object System.Windows.Forms.Label
$label1.Text = "Primary Model:"
$label1.Location = New-Object System.Drawing.Point(20, 20)
$label1.AutoSize = $true
$form.Controls.Add($label1)

$primaryCombo = New-Object System.Windows.Forms.ComboBox
$primaryCombo.Location = New-Object System.Drawing.Point(20, 45)
$primaryCombo.Size = New-Object System.Drawing.Size(600, 30)
$primaryCombo.DropDownStyle = "DropDownList"
foreach ($model in $modelList) {
    [void]$primaryCombo.Items.Add($model.FriendlyName)
}
$form.Controls.Add($primaryCombo)

$label2 = New-Object System.Windows.Forms.Label
$label2.Text = "Fallback Model:"
$label2.Location = New-Object System.Drawing.Point(20, 90)
$label2.AutoSize = $true
$form.Controls.Add($label2)

$fallbackCombo = New-Object System.Windows.Forms.ComboBox
$fallbackCombo.Location = New-Object System.Drawing.Point(20, 115)
$fallbackCombo.Size = New-Object System.Drawing.Size(600, 30)
$fallbackCombo.DropDownStyle = "DropDownList"
foreach ($model in $modelList) {
    [void]$fallbackCombo.Items.Add($model.FriendlyName)
}
$form.Controls.Add($fallbackCombo)

# Bidirectional toggle
$bidirectionalCheck = New-Object System.Windows.Forms.CheckBox
$bidirectionalCheck.Text = "Enable bidirectional fallback (if fallback fails, return to primary)"
$bidirectionalCheck.Location = New-Object System.Drawing.Point(20, 160)
$bidirectionalCheck.Size = New-Object System.Drawing.Size(600, 25)
$bidirectionalCheck.Checked = $true
$form.Controls.Add($bidirectionalCheck)

$label3 = New-Object System.Windows.Forms.Label
$label3.Text = "Current Live Model:"
$label3.Location = New-Object System.Drawing.Point(20, 200)
$label3.AutoSize = $true
$form.Controls.Add($label3)

$liveLabel = New-Object System.Windows.Forms.Label
$liveLabel.Location = New-Object System.Drawing.Point(20, 225)
$liveLabel.Size = New-Object System.Drawing.Size(600, 25)
$liveLabel.Text = "Checking..."
$form.Controls.Add($liveLabel)

# Get current live model
try {
    $response = Invoke-RestMethod -Uri "http://127.0.0.1:$strataPort/v1/models" -TimeoutSec 5
    if ($response.data.Count -gt 0) {
        $liveLabel.Text = $response.data[0].id
    } else {
        $liveLabel.Text = "No model loaded"
    }
} catch {
    $liveLabel.Text = "Strata not responding on port $strataPort"
}

# Save button
$saveButton = New-Object System.Windows.Forms.Button
$saveButton.Text = "Save Fallback Configuration"
$saveButton.Location = New-Object System.Drawing.Point(20, 270)
$saveButton.Size = New-Object System.Drawing.Size(200, 40)
$saveButton.Add_Click({
    $primaryIndex = $primaryCombo.SelectedIndex
    $fallbackIndex = $fallbackCombo.SelectedIndex
    
    if ($primaryIndex -lt 0 -or $fallbackIndex -lt 0) {
        [System.Windows.Forms.MessageBox]::Show("Please select both primary and fallback models.", "Error")
        return
    }
    
    $primaryModel = $modelList[$primaryIndex]
    $fallbackModel = $modelList[$fallbackIndex]
    
    # Save to config file (portable path)
    $configDir = Join-Path $env:LOCALAPPDATA "hermes"
    if (!(Test-Path $configDir)) {
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
    }
    
    $config = @{
        primary_model = $primaryModel.Name
        fallback_model = $fallbackModel.Name
        bidirectional = $bidirectionalCheck.Checked
        strata_port = $strataPort
        last_updated = (Get-Date).ToString("o")
    }
    
    $config | ConvertTo-Json | Set-Content (Join-Path $configDir "fallback-config.json")
    
    [System.Windows.Forms.MessageBox]::Show(
        "Fallback configured:`n`nPrimary: $($primaryModel.FriendlyName)`nFallback: $($fallbackModel.FriendlyName)`nBidirectional: $($bidirectionalCheck.Checked)",
        "Success"
    )
})
$form.Controls.Add($saveButton)

# Load existing config (portable path)
$configFile = Join-Path $env:LOCALAPPDATA "hermes\fallback-config.json"
if (Test-Path $configFile) {
    try {
        $config = Get-Content $configFile | ConvertFrom-Json
        if ($config.primary_model) {
            $idx = ($modelList | Where-Object { $_.Name -eq $config.primary_model }).Name
            if ($idx) {
                $primaryCombo.SelectedIndex = ($modelList.Name.IndexOf($idx))
            }
        }
        if ($config.fallback_model) {
            $idx = ($modelList | Where-Object { $_.Name -eq $config.fallback_model }).Name
            if ($idx) {
                $fallbackCombo.SelectedIndex = ($modelList.Name.IndexOf($idx))
            }
        }
        if ($config.bidirectional) {
            $bidirectionalCheck.Checked = $config.bidirectional
        }
        if ($config.strata_port) {
            $strataPort = $config.strata_port
        }
    } catch {
        # Ignore config errors
    }
}

# Close button
$closeButton = New-Object System.Windows.Forms.Button
$closeButton.Text = "Close"
$closeButton.Location = New-Object System.Drawing.Point(520, 270)
$closeButton.Size = New-Object System.Drawing.Size(100, 40)
$closeButton.Add_Click({
    $form.Close()
})
$form.Controls.Add($closeButton)

# Show form
[void]$form.ShowDialog()