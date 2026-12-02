# Ply Splice Generator - simple window front end for ply-splice.ps1
# Uses only what ships with Windows (PowerShell 5.1 + .NET Framework). Nothing to install.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$here   = Split-Path -Parent $MyInvocation.MyCommand.Path
$engine = Join-Path $here 'ply-splice.ps1'

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Ply Splice Generator'
$form.Size = New-Object System.Drawing.Size(760, 808)
$form.MinimumSize = New-Object System.Drawing.Size(760, 700)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

function New-Pt($x, $y) { New-Object System.Drawing.Point($x, $y) }
function New-Sz($w, $h) { New-Object System.Drawing.Size($w, $h) }
function Add-Label($parent, $text, $x, $y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Pt $x $y; $l.AutoSize = $true
    $parent.Controls.Add($l); return $l
}
function Add-Box($parent, $text, $x, $y, $w) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Text = $text; $t.Location = New-Pt $x $y; $t.Width = $w
    $parent.Controls.Add($t); return $t
}
function Add-Button($parent, $text, $x, $y, $w, $h) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.Location = New-Pt $x $y; $b.Size = New-Sz $w $h
    $parent.Controls.Add($b); return $b
}

# ---- 1. material: butt (tape) or overlap (fabric) splices, and the stagger rules ----
$grpMat = New-Object System.Windows.Forms.GroupBox
$grpMat.Text = '1. Material (choose one)'; $grpMat.Location = New-Pt 12 8; $grpMat.Size = New-Sz 720 52
$form.Controls.Add($grpMat)
$rbTape = New-Object System.Windows.Forms.RadioButton
$rbTape.Text = 'Tape  (butt splices)'; $rbTape.Location = New-Pt 12 21; $rbTape.AutoSize = $true
$rbFab = New-Object System.Windows.Forms.RadioButton
$rbFab.Text = 'Fabric  (overlap splices)'; $rbFab.Location = New-Pt 180 21; $rbFab.AutoSize = $true
$grpMat.Controls.AddRange(@($rbTape, $rbFab))
$rbTape.Checked = $true   # Tape is the default
$lblOv = Add-Label $grpMat 'Overlap (0.5 - 1.0 in)' 400 23
$tbOv = Add-Box $grpMat '0.5' 535 20 60
$setOv = { $tbOv.Enabled = $rbFab.Checked; $lblOv.Enabled = $rbFab.Checked }
$rbTape.Add_CheckedChanged($setOv); $rbFab.Add_CheckedChanged($setOv); & $setOv

# ---- 2. panel and roll. Height = vertical edge (engine -PanelWidth), width = horizontal edge (engine -PanelLength) ----
$grpPan = New-Object System.Windows.Forms.GroupBox
$grpPan.Text = '2. Panel and roll (inches)'; $grpPan.Location = New-Pt 12 66; $grpPan.Size = New-Sz 720 110
$form.Controls.Add($grpPan)
[void](Add-Label $grpPan 'Panel name (optional)'    12 24);  $tbName = Add-Box $grpPan ''   175 21 365
$nameHint = Add-Label $grpPan 'in front of file names' 552 24; $nameHint.ForeColor = [System.Drawing.Color]::DimGray
[void](Add-Label $grpPan 'Panel height (vertical)'  12 52);  $tbWid  = Add-Box $grpPan '44' 175 49 70
[void](Add-Label $grpPan 'Panel width (horizontal)' 12 80);  $tbLen  = Add-Box $grpPan '68' 175 77 70
[void](Add-Label $grpPan 'Roll width'               300 52); $tbRoll = Add-Box $grpPan '20' 470 49 70
[void](Add-Label $grpPan 'Max label text height'    300 80); $tbText = Add-Box $grpPan '2'  470 77 70
# which text goes on each splice in the DXFs (the fibre arrow is always drawn)
$grpLbl = New-Object System.Windows.Forms.GroupBox
$grpLbl.Text = 'Labels in the DXFs'; $grpLbl.Location = New-Pt 546 42; $grpLbl.Size = New-Sz 166 62
$grpPan.Controls.Add($grpLbl)
$cbLName  = New-Object System.Windows.Forms.CheckBox; $cbLName.Text  = 'Name';  $cbLName.Location  = New-Pt 6 18
$cbLPly   = New-Object System.Windows.Forms.CheckBox; $cbLPly.Text   = 'Ply';   $cbLPly.Location   = New-Pt 64 18
$cbLAngle = New-Object System.Windows.Forms.CheckBox; $cbLAngle.Text = 'Angle'; $cbLAngle.Location = New-Pt 6 40
$cbLSpl   = New-Object System.Windows.Forms.CheckBox; $cbLSpl.Text   = 'Splice'; $cbLSpl.Location   = New-Pt 64 40
$cbLArrow = New-Object System.Windows.Forms.CheckBox; $cbLArrow.Text = 'Arrow'; $cbLArrow.Location = New-Pt 108 18
foreach ($cb in @($cbLName, $cbLPly, $cbLAngle, $cbLSpl, $cbLArrow)) { $cb.AutoSize = $true; $cb.Checked = $true; $grpLbl.Controls.Add($cb) }
$cbLName.Checked = $false
(New-Object System.Windows.Forms.ToolTip).SetToolTip($cbLName, 'Put the panel name (above) on every splice')
(New-Object System.Windows.Forms.ToolTip).SetToolTip($cbLArrow, 'Double-ended arrow along the fibres, as long as the text')

# ---- 3. plies: one row per ply, in stacking order, with what to make for each ----
$grpPly = New-Object System.Windows.Forms.GroupBox
$grpPly.Text = '3. Plies in stacking order (top row = first ply)'
$grpPly.Location = New-Pt 12 182; $grpPly.Size = New-Sz 720 262
$form.Controls.Add($grpPly)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Pt 10 24; $grid.Size = New-Sz 225 228
$grid.AllowUserToAddRows = $false; $grid.AllowUserToResizeRows = $false; $grid.RowHeadersVisible = $false
$grid.SelectionMode = 'CellSelect'; $grid.MultiSelect = $false
$grid.ColumnHeadersHeightSizeMode = 'DisableResizing'; $grid.ColumnHeadersHeight = 24
$grid.BackgroundColor = [System.Drawing.SystemColors]::Window
$grid.EditMode = 'EditOnEnter'

function Add-TextCol($name, $head, $w) {
    $c = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $c.Name = $name; $c.HeaderText = $head; $c.Width = $w; $c.SortMode = 'NotSortable'
    [void]$grid.Columns.Add($c)
}
Add-TextCol 'Ply' 'Ply' 90
Add-TextCol 'Angle' ('Angle (' + [char]176 + ')') 110
$grid.Columns['Angle'].AutoSizeMode = 'Fill'
# ply numbers are automatic: 1, 2, 3 ... in stacking order (not editable)
$grid.Columns['Ply'].ReadOnly = $true
$grid.Columns['Ply'].DefaultCellStyle.BackColor = [System.Drawing.SystemColors]::Control
$grpPly.Controls.Add($grid)

function Update-PlyNumbers { for ($r = 0; $r -lt $grid.Rows.Count; $r++) { $grid.Rows[$r].Cells['Ply'].Value = [string]($r + 1) } }
function Add-PlyRow($ang) { [void]$grid.Rows.Add(@('', [string]$ang)); Update-PlyNumbers }
foreach ($a in @('0', '60', '-60')) { Add-PlyRow $a }
# clicking a ply number goes to its angle
$grid.Add_CellEnter({ param($s, $e) if ($e.ColumnIndex -eq 0) { $grid.BeginInvoke([Action]{ $grid.CurrentCell = $grid.Rows[$grid.CurrentCell.RowIndex].Cells['Angle'] }) | Out-Null } })

# buttons beside the table
$btnAdd = Add-Button $grpPly 'Add ply' 250 24 100 28
$btnDel = Add-Button $grpPly 'Remove' 250 58 100 28
$btnUp  = Add-Button $grpPly 'Move up' 250 92 100 28
$btnDn  = Add-Button $grpPly 'Move down' 250 126 100 28
$hint = Add-Label $grpPly ("Angle: degrees from 0" + [char]176 + " vertical,`r`ncounterclockwise positive.") 370 28
$hint.ForeColor = [System.Drawing.Color]::DimGray

# which drawings go in the single DXF (the panel layout is always in it)
$grpDxf = New-Object System.Windows.Forms.GroupBox
$grpDxf.Text = 'In the DXF file'; $grpDxf.Location = New-Pt 545 22; $grpDxf.Size = New-Sz 165 132
$grpPly.Controls.Add($grpDxf)
$cbRoll = New-Object System.Windows.Forms.CheckBox; $cbRoll.Text = 'Roll nesting'; $cbRoll.Location = New-Pt 10 20
$cbSpl  = New-Object System.Windows.Forms.CheckBox; $cbSpl.Text = 'Individual splices'; $cbSpl.Location = New-Pt 10 42
$cbTmpl = New-Object System.Windows.Forms.CheckBox; $cbTmpl.Text = 'Craft paper templates'; $cbTmpl.Location = New-Pt 10 64
foreach ($cb in @($cbRoll, $cbSpl, $cbTmpl)) { $cb.AutoSize = $true; $cb.Checked = $true; $grpDxf.Controls.Add($cb) }
$dxfHint = Add-Label $grpDxf "One DXF + the preview;`r`npanel layout always in it" 10 90; $dxfHint.ForeColor = [System.Drawing.Color]::DimGray

# staggering: how plies whose splices run the same way are moved apart
$pnlStag = New-Object System.Windows.Forms.Panel
$pnlStag.Location = New-Pt 250 160; $pnlStag.Size = New-Sz 290 96
$grpPly.Controls.Add($pnlStag)
[void](Add-Label $pnlStag 'Staggering:' 0 2)
$rbBest = New-Object System.Windows.Forms.RadioButton
$rbBest.Text = 'Best pieces - shift strips for the biggest pieces'; $rbBest.Location = New-Pt 4 22; $rbBest.AutoSize = $true; $rbBest.Checked = $true
$rbEven = New-Object System.Windows.Forms.RadioButton
$rbEven.Text = 'Evenly spaced - same-angle plies, equal steps'; $rbEven.Location = New-Pt 4 45; $rbEven.AutoSize = $true
$pnlStag.Controls.AddRange(@($rbBest, $rbEven))
$cbCentred = New-Object System.Windows.Forms.CheckBox
$cbCentred.Text = "Start each direction's first ply centred"
(New-Object System.Windows.Forms.ToolTip).SetToolTip($cbCentred, "Untick to let the first ply move too, for bigger pieces")
$cbCentred.Location = New-Pt 4 70; $cbCentred.AutoSize = $true; $cbCentred.Checked = $true
$pnlStag.Controls.Add($cbCentred)

# splice rule values, below the DXF box (defaults: stagger 3 in Tape / 6 in Fabric, spacing 1.5 in)
$grpRules = New-Object System.Windows.Forms.GroupBox
$grpRules.Text = 'Splice rules (in)'; $grpRules.Location = New-Pt 545 158; $grpRules.Size = New-Sz 165 96
$grpPly.Controls.Add($grpRules)
[void](Add-Label $grpRules 'Min stagger' 8 23);  $tbStag  = Add-Box $grpRules '3'   100 20 55
[void](Add-Label $grpRules 'Min spacing' 8 50);  $tbSpace = Add-Box $grpRules '1.5' 100 47 55
$ruleHint = Add-Label $grpRules 'same-direction plies' 8 74; $ruleHint.ForeColor = [System.Drawing.Color]::DimGray
$tt = New-Object System.Windows.Forms.ToolTip
$tt.SetToolTip($tbStag, 'Smallest distance between the splices of a ply and the nearest earlier ply whose splices run the same way (default 3 in Tape, 6 in Fabric)')
$tt.SetToolTip($tbSpace, 'Smallest distance between the splices of same-direction plies with fewer than 6 plies between them (default 1.5 in)')
# switching material swaps the stagger default (3 in Tape / 6 in Fabric) unless it was changed by hand
$setStagDef = { if ($rbFab.Checked -and $tbStag.Text.Trim() -eq '3') { $tbStag.Text = '6' } elseif ($rbTape.Checked -and $tbStag.Text.Trim() -eq '6') { $tbStag.Text = '3' } }
$rbTape.Add_CheckedChanged($setStagDef); $rbFab.Add_CheckedChanged($setStagDef)

$btnAdd.Add_Click({
    $grid.EndEdit() | Out-Null
    Add-PlyRow '0'
    $grid.CurrentCell = $grid.Rows[$grid.Rows.Count - 1].Cells['Angle']; $grid.BeginEdit($true) | Out-Null
})
$btnDel.Add_Click({
    if ($grid.CurrentCell -eq $null) { return }
    $grid.EndEdit() | Out-Null; $grid.Rows.RemoveAt($grid.CurrentCell.RowIndex); Update-PlyNumbers
})
function Move-Row($d) {
    if ($grid.CurrentCell -eq $null) { return }
    $grid.EndEdit() | Out-Null
    $i = $grid.CurrentCell.RowIndex; $c = $grid.CurrentCell.ColumnIndex; $j = $i + $d
    if ($j -lt 0 -or $j -ge $grid.Rows.Count) { return }
    $row = $grid.Rows[$i]; $grid.Rows.RemoveAt($i); $grid.Rows.Insert($j, $row); Update-PlyNumbers
    $grid.CurrentCell = $grid.Rows[$j].Cells['Angle']
}
$btnUp.Add_Click({ Move-Row -1 }); $btnDn.Add_Click({ Move-Row 1 })

# ---- 4. output folder and run ----
[void](Add-Label $form 'Output folder' 14 457)
$tbOut = Add-Box $form (Join-Path $here 'Output') 110 454 520
$btnBrowse = Add-Button $form 'Browse...' 640 452 92 25
$btnBrowse.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.SelectedPath = $tbOut.Text
    if ($d.ShowDialog() -eq 'OK') { $tbOut.Text = $d.SelectedPath }
})
$btnCheck = Add-Button $form 'Check layout' 12 488 120 30
$btnRun   = Add-Button $form 'Generate files' 142 488 120 30
$btnOpen  = Add-Button $form 'Open output folder' 272 488 140 30
$btnOpen.Add_Click({ if (Test-Path $tbOut.Text) { Start-Process explorer.exe $tbOut.Text } })
$cbPreview = New-Object System.Windows.Forms.CheckBox
$cbPreview.Text = 'Open the preview when done'; $cbPreview.Checked = $true; $cbPreview.AutoSize = $true
$cbPreview.Location = New-Pt 430 494
$form.Controls.Add($cbPreview)

# bottom of the window: "Layout" (all plies overlaid + rule status) and "Log" (text output)
$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Location = New-Pt 12 528; $tabs.Size = New-Sz 720 208; $tabs.Anchor = 'Top, Bottom, Left, Right'
$form.Controls.Add($tabs)
$tabLay = New-Object System.Windows.Forms.TabPage; $tabLay.Text = 'Layout - all plies overlaid'
$tabLog = New-Object System.Windows.Forms.TabPage; $tabLog.Text = 'Log'
$tabs.TabPages.AddRange(@($tabLay, $tabLog))
$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Dock = 'Bottom'; $lblStatus.Height = 40; $lblStatus.Padding = New-Object System.Windows.Forms.Padding(6, 4, 6, 2)
$lblStatus.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$lblStatus.Text = 'Click "Check layout" to see all the plies overlaid and the splice rule check (no files are made).'
$lblStatus.ForeColor = [System.Drawing.Color]::DimGray
$pb = New-Object System.Windows.Forms.PictureBox
$pb.Dock = 'Fill'; $pb.BackColor = [System.Drawing.Color]::White
$tabLay.Controls.Add($pb); $tabLay.Controls.Add($lblStatus)
$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Both'; $log.WordWrap = $false
$log.Dock = 'Fill'; $log.Font = New-Object System.Drawing.Font('Consolas', 9)
$tabLog.Controls.Add($log)

function Write-Log($s) { $log.AppendText($s + "`r`n"); [System.Windows.Forms.Application]::DoEvents() }
function Get-Num($box, $name) {
    $v = 0.0
    if (-not [double]::TryParse($box.Text.Trim(), [ref]$v) -or $v -le 0) { throw "$name must be a positive number." }
    return $v
}

# read and check the inputs; returns them, or shows what is wrong and returns $null
function Get-Inputs {
    $grid.EndEdit() | Out-Null
    try {
        if (-not ($rbTape.Checked -or $rbFab.Checked)) { throw 'Choose the material: Tape or Fabric.' }
        $mat = 'Tape'; $ov = 0.5
        if ($rbFab.Checked) {
            $mat = 'Fabric'; $ov = Get-Num $tbOv 'Overlap'
            if ($ov -lt 0.5 -or $ov -gt 1.0) { throw 'Overlap must be 0.5 to 1.0 in.' }
        }
        $wid = Get-Num $tbWid 'Panel height'; $len = Get-Num $tbLen 'Panel width'
        $roll = Get-Num $tbRoll 'Roll width'; $th = Get-Num $tbText 'Max label text height'
        $mStag = Get-Num $tbStag 'Min stagger'; $mSpace = Get-Num $tbSpace 'Min spacing'
        if ($grid.Rows.Count -eq 0) { throw 'Add at least one ply.' }
        $plies = @(); $seen = @{}
        foreach ($row in $grid.Rows) {
            $id = ([string]$row.Cells['Ply'].Value).Trim(); $at = ([string]$row.Cells['Angle'].Value).Trim(); $a = 0.0
            if (-not $id) { throw "Row $($row.Index + 1): enter the ply number." }
            if ($id -match '[:,\s]') { throw "Ply '$id': use a ply number or name without spaces, commas or colons." }
            if ($seen.ContainsKey($id)) { throw "Ply '$id' is entered twice." }
            $seen[$id] = 1
            if (-not [double]::TryParse($at, [ref]$a)) { throw "Ply ${id}: enter the angle in degrees, e.g. 45 or -45." }
            $plies += ,@($id, $a)
        }
        $out = $tbOut.Text.Trim()
        if (-not $out) { throw 'Choose an output folder.' }
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Check inputs') | Out-Null; return $null }
    return @{ Mat = $mat; Ov = $ov; Wid = $wid; Len = $len; Roll = $roll; Th = $th; Plies = $plies; Out = $out; Stag = $mStag; Space = $mSpace }
}

# the engine's command line for these inputs (-CheckOnly: quick layout check, no files)
function Get-EngineArgs($in, [switch]$Check) {
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $plySpec = ($in.Plies | ForEach-Object { "$($_[0]):$($_[1].ToString($inv))" }) -join ','
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$engine`"",
           '-PanelLength', $in.Len.ToString($inv), '-PanelWidth', $in.Wid.ToString($inv),
           '-RollWidth', $in.Roll.ToString($inv), '-Plies', "`"$plySpec`"",
           '-NestGap', '1', '-TextHeight', $in.Th.ToString($inv), '-OutDir', "`"$($in.Out)`"",
           '-Material', $in.Mat, '-Overlap', $in.Ov.ToString($inv),
           '-Outputs', ((@('Panel') + $(if ($cbRoll.Checked) { 'Roll' }) + $(if ($cbTmpl.Checked) { 'Template' }) + $(if ($cbSpl.Checked) { 'Splices' })) -join ','))
    $pname = ($tbName.Text -replace '"', '').Trim()
    if ($pname) { $a += @('-Name', "`"$pname`"") }
    $a += @('-Stagger', $(if ($rbEven.Checked) { 'Even' } else { 'Best' }))
    if (-not $cbCentred.Checked) { $a += '-FreeFirst' }
    $lp = @(); if ($cbLName.Checked) { $lp += 'Name' }; if ($cbLPly.Checked) { $lp += 'Ply' }; if ($cbLAngle.Checked) { $lp += 'Angle' }; if ($cbLSpl.Checked) { $lp += 'Splice' }; if ($cbLArrow.Checked) { $lp += 'Arrow' }
    $a += @('-Label', $(if ($lp) { $lp -join ',' } else { 'none' }))
    $a += @('-MinStagger', $in.Stag.ToString($inv), '-MinSpacing', $in.Space.ToString($inv))
    if ($Check) { $a += '-CheckOnly' }
    return ($a -join ' ')
}

# the layout picture: every ply's splice lines on the panel, one colour per ply, with a legend
$script:plyColors = @('#0000ff', '#ff7f00', '#ff00ff', '#00a8a8', '#e00000', '#00a000', '#7f00ff', '#b08000', '#0070c0', '#c00060', '#4c8000', '#005c80')
$script:ovL = 0; $script:ovW = 0; $script:ovPly = @(); $script:ovSeg = @()
$pb.Add_Paint({
    param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
    $L = $script:ovL; $W = $script:ovW; if ($L -le 0 -or $W -le 0) { return }
    # legend: as many rows as fit the height, then more columns
    $n = [Math]::Max(1, $script:ovPly.Count); $rowH = 18; $perCol = [Math]::Max(1, [Math]::Floor(($s.Height - 8) / $rowH)); $cols = [Math]::Ceiling($n / $perCol)
    $legW = 125 * $cols + 10; $sc = [Math]::Min(($s.Width - $legW - 30) / $L, ($s.Height - 16) / $W); $ox = 12; $oy = ($s.Height - $W * $sc) / 2
    $g.DrawRectangle((New-Object System.Drawing.Pen([System.Drawing.Color]::Gray, 2)), [float]$ox, [float]$oy, [float]($L * $sc), [float]($W * $sc))
    foreach ($sg in $script:ovSeg) {
        $pen = New-Object System.Drawing.Pen([System.Drawing.ColorTranslator]::FromHtml($script:plyColors[$sg[0] % $script:plyColors.Count]), 2)
        $g.DrawLine($pen, [float]($ox + $sg[1] * $sc), [float]($oy + ($W - $sg[2]) * $sc), [float]($ox + $sg[3] * $sc), [float]($oy + ($W - $sg[4]) * $sc))
    }
    $lx0 = $ox + $L * $sc + 20; $fnt = New-Object System.Drawing.Font('Segoe UI', 9)
    for ($i = 0; $i -lt $script:ovPly.Count; $i++) {
        $col = [System.Drawing.ColorTranslator]::FromHtml($script:plyColors[$i % $script:plyColors.Count])
        $lx = $lx0 + [Math]::Floor($i / $perCol) * 125; $ly = 4 + ($i % $perCol) * $rowH
        $g.DrawLine((New-Object System.Drawing.Pen($col, 3)), [float]$lx, [float]($ly + 8), [float]($lx + 26), [float]($ly + 8))
        $ang = [double]::Parse($script:ovPly[$i][1], [System.Globalization.CultureInfo]::InvariantCulture)
        $txt = 'Ply ' + $script:ovPly[$i][0] + ' (' + $(if ($ang -gt 0) { '+' } else { '' }) + $script:ovPly[$i][1] + [char]176 + ')'
        $g.DrawString($txt, $fnt, (New-Object System.Drawing.SolidBrush($col)), [float]($lx + 32), [float]$ly)
    }
})
$pb.Add_Resize({ $pb.Invalidate() })


# ---- status bar at the very bottom: what is happening + a progress bar ----
$statusBar = New-Object System.Windows.Forms.StatusStrip
$stText = New-Object System.Windows.Forms.ToolStripStatusLabel; $stText.Spring = $true; $stText.TextAlign = 'MiddleLeft'; $stText.Text = 'Ready'
$stBar = New-Object System.Windows.Forms.ToolStripProgressBar; $stBar.Size = New-Object System.Drawing.Size(220, 16); $stBar.Visible = $false
$statusBar.Items.AddRange(@($stText, $stBar))
$form.Controls.Add($statusBar)
function Set-Busy($busy, $text) {
    $btnCheck.Enabled = -not $busy; $btnRun.Enabled = -not $busy; $grpMat.Enabled = -not $busy; $grpPan.Enabled = -not $busy; $grpPly.Enabled = -not $busy
    $form.Cursor = $(if ($busy) { 'AppStarting' } else { 'Default' })
    $stText.Text = $text; $stBar.Visible = $busy
    if ($busy) { $stBar.Style = 'Marquee'; $stBar.MarqueeAnimationSpeed = 30 } else { $stBar.Style = 'Blocks'; $stBar.Value = 0 }
}

# run the engine without freezing the window: read its output line by line while the window keeps working.
# PROGRESS lines move the progress bar; every other line goes to $onLine. Returns the exit code, errors and output.
$script:engineProc = $null
function Invoke-Engine($arguments, [scriptblock]$onLine) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'; $psi.Arguments = $arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi); $script:engineProc = $proc
    $errTask = $proc.StandardError.ReadToEndAsync()
    $sb = New-Object System.Text.StringBuilder
    $task = $proc.StandardOutput.ReadLineAsync()
    while ($true) {
        if ($task.IsCompleted) {
            $line = $task.Result
            if ($null -eq $line) { break }
            if ($line -cmatch '^PROGRESS (\d+) (\d+) (.*)$') {
                $k = [int]$Matches[1]; $n = [int]$Matches[2]
                $stBar.Style = 'Blocks'; $stBar.Maximum = $n; $stBar.Value = [Math]::Min($k, $n)
                $stText.Text = "Step $k of ${n}: $($Matches[3]) ..."
                if ($env:PLYSPLICE_SELFTEST -and $k -eq 5 -and -not $script:midShot) {   # self-test: picture of the window mid-run
                    $script:midShot = $true; [System.Windows.Forms.Application]::DoEvents()
                    $bm = New-Object System.Drawing.Bitmap($form.Width, $form.Height); $form.DrawToBitmap($bm, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
                    $bm.Save((Join-Path $tbOut.Text 'selftest_mid.png')) }
            } else { [void]$sb.AppendLine($line); if ($onLine) { & $onLine $line } }
            $task = $proc.StandardOutput.ReadLineAsync()
        } else {
            [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20
        }
    }
    $proc.WaitForExit(); $script:engineProc = $null
    return @{ Exit = $proc.ExitCode; Err = $errTask.Result; Out = $sb.ToString() }
}
# closing the window while it is working: ask, then stop the engine
$form.Add_FormClosing({
    param($s, $e)
    if ($script:engineProc -and -not $script:engineProc.HasExited) {
        if (-not $env:PLYSPLICE_SELFTEST -and [System.Windows.Forms.MessageBox]::Show('The generator is still working. Stop it and close?', 'Still working', 'YesNo', 'Question') -ne 'Yes') { $e.Cancel = $true; return }
        try { $script:engineProc.Kill() } catch { }
    }
})

# quick layout check (no files): draws the overlay, sets the status line, puts the details in the log.
# Returns $true when every splice rule is met.
function Invoke-Check($in) {
    $lblStatus.ForeColor = [System.Drawing.Color]::DimGray; $lblStatus.Text = 'Checking the layout ...'
    $tabs.SelectedTab = $tabLay
    Set-Busy $true 'Checking the layout ...'
    $r = Invoke-Engine (Get-EngineArgs $in -Check) $null
    Set-Busy $false 'Ready'
    if (($r.Exit -ne 0 -and $r.Exit -ne 3) -or $r.Err.Trim()) {
        $lblStatus.ForeColor = [System.Drawing.Color]::Red; $lblStatus.Text = 'The layout check failed - see the Log tab.'
        $log.Clear(); Write-Log "ERROR:`r`n$($r.Err)"; return $false
    }
    $outText = $r.Out
    $script:ovL = 0; $script:ovW = 0; $script:ovPly = @(); $script:ovSeg = @()
    $log.Clear()
    foreach ($ln in ($outText -split "`r?`n")) {
        if ($ln -cmatch '^PANEL (\S+) (\S+)') { $script:ovL = [double]$Matches[1]; $script:ovW = [double]$Matches[2] }
        elseif ($ln -cmatch '^PLY (\d+) (\S+) (\S+)') { $script:ovPly += ,@($Matches[2], $Matches[3]) }
        elseif ($ln -cmatch '^SEG (\d+) (\S+) (\S+) (\S+) (\S+)') { $script:ovSeg += ,@([int]$Matches[1], [double]$Matches[2], [double]$Matches[3], [double]$Matches[4], [double]$Matches[5]) }
        elseif ($ln -notmatch '^Files written to') { $log.AppendText($ln + "`r`n") }
    }
    $pb.Invalidate()
    $ok = $r.Exit -eq 0
    if ($ok) {
        $note = if ($outText -match 'NOTE: ') { ' Note: a different staggering was used to meet the rules - see the Log tab.' } else { '' }
        $lblStatus.ForeColor = [System.Drawing.Color]::Green
        $lblStatus.Text = "All splice rules met ($($in.Plies.Count) plies)." + $note
    } else {
        $lblStatus.ForeColor = [System.Drawing.Color]::Red
        $lblStatus.Text = "The splice rules can't be met with these inputs - no files can be made. See the FAIL lines in the Log tab; change the roll width, ply angles or stacking order."
    }
    return $ok
}

$btnCheck.Add_Click({ $in = Get-Inputs; if ($in) { [void](Invoke-Check $in) } })

$btnRun.Add_Click({
    $in = Get-Inputs; if (-not $in) { return }
    # refresh the layout picture first; if the rules can't be met, stop here
    if (-not (Invoke-Check $in)) {
        if (-not $env:PLYSPLICE_SELFTEST) { [System.Windows.Forms.MessageBox]::Show("The splice rules can't be met with these inputs, so no files were made.`r`n`r`nSee the FAIL lines in the Log tab, change the inputs and try again.", 'Splice rules not met', 'OK', 'Warning') | Out-Null }
        return
    }
    $log.Clear()
    $out = $in.Out
    New-Item -ItemType Directory -Force $out | Out-Null
    $lblStatus.ForeColor = [System.Drawing.Color]::DimGray; $lblStatus.Text = 'All splice rules met. Making the files - see the progress bar below ...'
    Set-Busy $true 'Starting ...'
    Write-Log "Generating $($in.Plies.Count) plies"
    Write-Log ''
    $script:htmlOut = $null
    $r = Invoke-Engine ((Get-EngineArgs $in) + ' -ShowProgress') {
        param($line)
        if ($line -match '^Files: .*?([^,]*_Preview\.html)') { $script:htmlOut = Join-Path $out $Matches[1].Trim() }
        if ($line -notmatch '^Files written to') { $log.AppendText($line + "`r`n") }
    }
    $html = $script:htmlOut
    if ($r.Exit -eq 3) {   # the splice rules can't be met: nothing was made
        $html = $null; $fails = ($log.Lines | Where-Object { $_ -match '^\s+FAIL ' }) -join "`r`n"
        if (-not $env:PLYSPLICE_SELFTEST) { [System.Windows.Forms.MessageBox]::Show("The splice rules can't be met with these inputs, so no files were made.`r`n`r`n$fails`r`n`r`nChange the inputs (roll width, ply angles or stacking order) and try again.", 'Splice rules not met', 'OK', 'Warning') | Out-Null }
    } elseif ($r.Exit -ne 0 -or $r.Err.Trim()) { Write-Log "ERROR:`r`n$($r.Err)"; $html = $null }
    if ($r.Exit -eq 0) {
        Write-Log "Done. Files are in: $out"
        $lblStatus.ForeColor = [System.Drawing.Color]::Green; $lblStatus.Text = "All splice rules met. Files made in: $out  (details in the Log tab)"
        Set-Busy $false 'Done - files made.'
    } else {
        Write-Log "Stopped - no files were made."
        $lblStatus.ForeColor = [System.Drawing.Color]::Red; $lblStatus.Text = 'Stopped - no files were made. See the Log tab.'
        Set-Busy $false 'Stopped.'
    }
    if ($cbPreview.Checked -and $html -and (Test-Path $html)) { Start-Process $html }
})

# Self-test hook (used only for checking the tool): fill in, run, save the log, close.
#   PLYSPLICE_PLIES = "ply, angle;ply, angle;..."
if ($env:PLYSPLICE_SELFTEST) {
    if ($env:PLYSPLICE_DIMS) { $d = $env:PLYSPLICE_DIMS -split 'x'; $tbWid.Text = $d[0]; $tbLen.Text = $d[1] }
    if ($env:PLYSPLICE_RULES) { $d = $env:PLYSPLICE_RULES -split ','; $tbStag.Text = $d[0]; $tbSpace.Text = $d[1] }
    if ($env:PLYSPLICE_MATERIAL -eq 'Fabric') { $rbFab.Checked = $true } else { $rbTape.Checked = $true }
    if ($env:PLYSPLICE_PLIES) {
        $grid.Rows.Clear()
        foreach ($e in ($env:PLYSPLICE_PLIES -split ';')) { $f = @($e -split ',' | ForEach-Object { $_.Trim() }); Add-PlyRow $f[-1] }
    }
    if ($env:PLYSPLICE_ROLL) { $tbRoll.Text = $env:PLYSPLICE_ROLL }
    if ($env:PLYSPLICE_NAME) { $tbName.Text = $env:PLYSPLICE_NAME }
    if ($env:PLYSPLICE_LABEL) { $lb = $env:PLYSPLICE_LABEL; $cbLName.Checked = $lb -match 'Name'; $cbLPly.Checked = $lb -match 'Ply'; $cbLAngle.Checked = $lb -match 'Angle'; $cbLSpl.Checked = $lb -match 'Splice'; $cbLArrow.Checked = $lb -match 'Arrow' }
    if ($env:PLYSPLICE_OUTPUTS) { $cbRoll.Checked = $env:PLYSPLICE_OUTPUTS -match 'Roll'; $cbSpl.Checked = $env:PLYSPLICE_OUTPUTS -match 'Splices'; $cbTmpl.Checked = $env:PLYSPLICE_OUTPUTS -match 'Template' }
    if ($env:PLYSPLICE_SYM -eq 'E') { $rbEven.Checked = $true } else { $rbBest.Checked = $true }
    $cbCentred.Checked = ($env:PLYSPLICE_FREE -ne '1')
    if ($env:PLYSPLICE_SELFTEST -ne 'default') { $tbOut.Text = $env:PLYSPLICE_SELFTEST }; $cbPreview.Checked = $false
    $form.Add_Shown({ if ($env:PLYSPLICE_CHECK -eq '1') { $btnCheck.PerformClick() } else { $btnRun.PerformClick() }; $log.Text | Set-Content -Encoding utf8 (Join-Path $tbOut.Text 'selftest.log')
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height); $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save((Join-Path $tbOut.Text 'selftest.png')); $form.Close() })
}

[void]$form.ShowDialog()
