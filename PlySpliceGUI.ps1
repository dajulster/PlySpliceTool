# Ply Splice Generator - simple window front end for ply-splice.ps1
# Uses only what ships with Windows (PowerShell 5.1 + .NET Framework). Nothing to install.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$here   = Split-Path -Parent $MyInvocation.MyCommand.Path
$engine = Join-Path $here 'ply-splice.ps1'

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Ply Splice Generator'
$form.Size = New-Object System.Drawing.Size(640, 640)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

function Add-Label($text, $x, $y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point($x, $y); $l.AutoSize = $true
    $form.Controls.Add($l)
}
function Add-Box($text, $x, $y, $w) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Text = $text; $t.Location = New-Object System.Drawing.Point($x, $y); $t.Width = $w
    $form.Controls.Add($t); return $t
}

# Height = vertical edge (engine -PanelWidth), Width = horizontal edge (engine -PanelLength). Used exactly as typed.
Add-Label 'Panel height (vertical, in)'  15 18;  $tbWid  = Add-Box ''  230 15 80
Add-Label 'Panel width (horizontal, in)' 15 48;  $tbLen  = Add-Box ''  230 45 80
Add-Label 'Roll width (in)'              15 78;  $tbRoll = Add-Box '20' 230 75 80
Add-Label 'Max label text height (in)'   15 108; $tbText = Add-Box '1'  230 105 80

Add-Label 'Plies - one per line: ply number, angle' 340 18
Add-Label ("(angle in degrees from 0" + [char]176 + " vertical, CCW +)") 340 36
$tbPlies = New-Object System.Windows.Forms.TextBox
$tbPlies.Multiline = $true; $tbPlies.ScrollBars = 'Vertical'
$tbPlies.Location = New-Object System.Drawing.Point(340, 58); $tbPlies.Size = New-Object System.Drawing.Size(270, 100)
$tbPlies.Font = New-Object System.Drawing.Font('Consolas', 10)
$tbPlies.Text = "1, 0`r`n2, 60`r`n3, -60"
$form.Controls.Add($tbPlies)

Add-Label 'Output folder' 15 178
$tbOut = Add-Box (Join-Path $here 'Output') 110 175 410
$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = 'Browse...'; $btnBrowse.Location = New-Object System.Drawing.Point(530, 173); $btnBrowse.Width = 80
$btnBrowse.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.SelectedPath = $tbOut.Text
    if ($d.ShowDialog() -eq 'OK') { $tbOut.Text = $d.SelectedPath }
})
$form.Controls.Add($btnBrowse)

$btnRun = New-Object System.Windows.Forms.Button
$btnRun.Text = 'Generate'; $btnRun.Location = New-Object System.Drawing.Point(15, 210); $btnRun.Size = New-Object System.Drawing.Size(120, 30)
$form.Controls.Add($btnRun)

$btnOpen = New-Object System.Windows.Forms.Button
$btnOpen.Text = 'Open output folder'; $btnOpen.Location = New-Object System.Drawing.Point(145, 210); $btnOpen.Size = New-Object System.Drawing.Size(140, 30)
$btnOpen.Add_Click({ if (Test-Path $tbOut.Text) { Start-Process explorer.exe $tbOut.Text } })
$form.Controls.Add($btnOpen)

$cbPreview = New-Object System.Windows.Forms.CheckBox
$cbPreview.Text = 'Open previews when done'; $cbPreview.Checked = $true; $cbPreview.AutoSize = $true
$cbPreview.Location = New-Object System.Drawing.Point(300, 216)
$form.Controls.Add($cbPreview)

$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Both'; $log.WordWrap = $false
$log.Location = New-Object System.Drawing.Point(15, 252); $log.Size = New-Object System.Drawing.Size(595, 335)
$log.Font = New-Object System.Drawing.Font('Consolas', 9)
$log.Anchor = 'Top, Bottom, Left, Right'
$form.Controls.Add($log)

function Write-Log($s) { $log.AppendText($s + "`r`n"); [System.Windows.Forms.Application]::DoEvents() }

function Get-Num($box, $name) {
    $v = 0.0
    if (-not [double]::TryParse($box.Text.Trim(), [ref]$v) -or $v -le 0) { throw "$name must be a positive number." }
    return $v
}

$btnRun.Add_Click({
    $log.Clear()
    try {
        $len = Get-Num $tbLen 'Panel width'; $wid = Get-Num $tbWid 'Panel height'
        $roll = Get-Num $tbRoll 'Roll width'; $gap = 1.0;$th = Get-Num $tbText 'Text height'
        $plies = @()
        foreach ($line in ($tbPlies.Text -split "`r?`n")) {
            $line = $line.Trim(); if (-not $line) { continue }
            $parts = $line -split '[,\s;]+' | Where-Object { $_ }
            $a = 0.0
            if ($parts.Count -ne 2 -or -not [double]::TryParse($parts[1], [ref]$a)) { throw "Can't read ply line '$line'. Use: ply, angle   e.g.  2, 60" }
            if ($parts[0] -match ':') { throw "Ply number '$($parts[0])' can't contain ':'." }
            $plies += ,@($parts[0], $a)
        }
        if (-not $plies) { throw 'Enter at least one ply.' }
        $out = $tbOut.Text.Trim()
        if (-not $out) { throw 'Choose an output folder.' }
        New-Item -ItemType Directory -Force $out | Out-Null
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Check inputs') | Out-Null; return }

    $btnRun.Enabled = $false
    $form.Cursor = 'WaitCursor'
    $previews = @()
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $plySpec = ($plies | ForEach-Object { "$($_[0]):$($_[1].ToString($inv))" }) -join ','
    Write-Log "Generating $($plies.Count) plies: $plySpec"
    Write-Log ''
    if ($true) {
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$engine`"",
                  '-PanelLength', $len.ToString($inv), '-PanelWidth', $wid.ToString($inv),
                  '-RollWidth', $roll.ToString($inv), '-Plies', "`"$plySpec`"",
                  '-NestGap', $gap.ToString($inv), '-TextHeight', $th.ToString($inv), '-OutDir', "`"$out`"")
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'powershell.exe'; $psi.Arguments = ($argList -join ' ')
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        while (-not $proc.StandardOutput.EndOfStream) {
            $line = $proc.StandardOutput.ReadLine()
            if ($line -notmatch '^Files written to') { Write-Log $line }
        }
        $proc.WaitForExit()
        $err = $errTask.Result
        if ($proc.ExitCode -ne 0 -or $err.Trim()) { Write-Log "ERROR:`r`n$err" }
        else {
            $html = Join-Path $out ("Panel{0}x{1}_Roll{2}_Preview.html" -f $wid.ToString($inv), $len.ToString($inv), $roll.ToString($inv))
            if (Test-Path $html) { $previews += $html }
        }
    }
    Write-Log "Done. Files are in: $out"
    $form.Cursor = 'Default'
    $btnRun.Enabled = $true
    if ($cbPreview.Checked) { foreach ($h in $previews) { Start-Process $h } }
})

# Self-test hook (used only for checking the tool): fill in, run, save the log, close.
if ($env:PLYSPLICE_SELFTEST) {
    $tbLen.Text = '58.5'; $tbWid.Text = '44'; if ($env:PLYSPLICE_SELFTEST -ne 'default') { $tbOut.Text = $env:PLYSPLICE_SELFTEST };$cbPreview.Checked = $false
    $form.Add_Shown({ $btnRun.PerformClick(); $log.Text | Set-Content -Encoding utf8 (Join-Path $tbOut.Text 'selftest.log')
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height); $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save((Join-Path $tbOut.Text 'selftest.png')); $form.Close() })
}

[void]$form.ShowDialog()
