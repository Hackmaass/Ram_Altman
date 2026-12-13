# Developer tool: opens the real RamAltman window, lets the read-only check finish, screenshots every step
# (Check, Review, Done, each Advanced tab, the pressure / lean / managed states) at the default and minimum sizes,
# checks keyboard ticking, then applies and undoes one scratch HKCU value through the window to prove the round trip.
# It runs a temporary COPY of RamAltman.ps1 with stubs injected, so the window's worker processes load the stubs too:
#   RAMALTMAN_SMOKE=stub       every write function is replaced (Apply returns simulated results, Undo/removal throw)
#   RAMALTMAN_SMOKE=roundtrip  the catalog is one scratch HKCU value and the undo log is a temporary file
# The product itself has no test hooks. Usage: powershell -NoProfile -STA -ExecutionPolicy Bypass -File tools\Invoke-GuiSmoke.ps1 [-OutDir <folder>]
param([string]$OutDir = (Join-Path ([IO.Path]::GetTempPath()) 'ramaltman_smoke'))
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
Remove-Item (Join-Path $OutDir '*') -Force -ErrorAction SilentlyContinue

$work = Join-Path ([IO.Path]::GetTempPath()) ('ramaltman_smoke_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
$copy = Join-Path $work 'RamAltman.ps1'
$text = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'RamAltman.ps1'))
$marker = "if (`$Lib) { return }"
if (-not $text.Contains($marker)) { throw 'the -Lib marker was not found in RamAltman.ps1' }
$inject = @'
if ($env:RAMALTMAN_SMOKE -eq 'stub') {
    function Invoke-ApplySet($tweaks) { $i = 0; foreach ($t in $tweaks) { $i++; Say "  smoke stub  $($t.Id)"; [pscustomobject]@{ Id = $t.Id; Error = $(if ($i -eq 2) { 'smoke stub: simulated failure' } elseif ($i -eq 3) { 'blocked: smoke stub, simulated gate' } else { $null }) } } }
    function Invoke-UndoAll { throw 'smoke stub: undo must not run' }
    function Remove-BloatApps { throw 'smoke stub: removal must not run' }
    function Invoke-Tweak { throw 'smoke stub: no writes' }
} elseif ($env:RAMALTMAN_SMOKE -eq 'roundtrip') {
    $script:LogPath = $env:RAMALTMAN_SMOKE_LOG
    function Get-Catalog { New-Reg 'smoke:rt' 'Smoke' 'Low' 'Smoke scratch value' 'HKCU:\Software\RamAltmanSmoke\K' 'V' 1 }
}
'@
[IO.File]::WriteAllText($copy, $text.Replace($marker, $inject + $marker))
$env:RAMALTMAN_SMOKE = 'stub'
. $copy -Lib
try { Initialize-Environment 6>$null } catch { }
function Confirm-Action($Message, $Title) { $global:LastConfirm = $Message; $true }

$script:GuiHook = {
    param($w)
    $global:SmokeWin = $w; $global:Stage = 0; $global:Ticks = 0
    $global:Shot = {
        param($name)
        $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]$global:SmokeWin.ActualWidth, [int]$global:SmokeWin.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
        $rtb.Render($global:SmokeWin)
        $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
        $fs = [IO.File]::Create((Join-Path $OutDir "$name.png")); $enc.Save($fs); $fs.Dispose()
    }
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(700)
    $t.add_Tick({
        $global:Ticks++
        if ($global:Ticks -gt 200) { "TIMEOUT at stage $global:Stage" | Out-File (Join-Path $OutDir summary.txt) -Append; $global:SmokeWin.Close(); return }
        $u = $script:Ui
        $steps = @(
            { if (-not $script:App.Data) { 'wait' } },
            { & $global:Shot '1_check' },
            { Set-Step 'Review' },
            { & $global:Shot '2_review'
              # Keyboard: Space on a focused row toggles its tick (and never a locked row).
              $g = $u.GridChanges; $first = $script:App.Rows[0]; $locked = $script:App.Rows | Where-Object { -not $_.CanSelect } | Select-Object -First 1
              $before = $first.IsSelected; Switch-RowTick $g $first; $mid = $first.IsSelected; Switch-RowTick $g $first
              $lb = $null; if ($locked) { $g.ScrollIntoView($locked); $g.UpdateLayout(); $lb = $locked.IsSelected; Switch-RowTick $g $locked }
              "KEYBOARD: toggle $before->$mid->$($first.IsSelected) lockedUnchanged=$(-not $locked -or ($locked.IsSelected -eq $lb)) applyLabel=[$($u.BtnApply.Content)]" | Out-File (Join-Path $OutDir summary.txt) -Append },
            { Invoke-GuiApply },
            { if ($script:App.Job) { 'wait' } },
            { & $global:Shot '3_done' },
            { Set-Step 'Advanced'; $u.TabsAdvanced.SelectedIndex = 0 },
            { & $global:Shot '4_adv_startup'; $u.TabsAdvanced.SelectedIndex = 1 },
            { & $global:Shot '5_adv_apps'; $u.TabsAdvanced.SelectedIndex = 2 },
            { & $global:Shot '6_adv_security'; $u.TabsAdvanced.SelectedIndex = 3 },
            { & $global:Shot '7_adv_history'; Set-Step 'Check' -NoAnim; $global:SmokeWin.Width = 920; $global:SmokeWin.Height = 640 },
            { & $global:Shot '8_check_min'; Set-Step 'Review' -NoAnim },
            { & $global:Shot '9_review_min' },
            # Other users' states, rendered from a modified copy of this PC's real scan (display only, nothing runs).
            { $global:RealData = $script:App.Data; Set-Step 'Check' -NoAnim; $global:SmokeWin.Width = 1100; $global:SmokeWin.Height = 760
              $d = $global:RealData.PSObject.Copy(); $m = $d.M.PSObject.Copy(); $m.AvailGB = 0.6; $m.CommitGB = 0.93 * $m.CommitLimitGB; $d.M = $m
              $d.Pressure = $true; $d.CommitPct = 93; $d.AvailPct = 3
              $d.Acts = @([pscustomobject]@{ Tone = 'warn'; Title = "Close or restart $($d.Top.App)"; Detail = ("It holds {0:N1} GB. One big app matters more than any tweak." -f ($d.Top.MB / 1024)) }) + @($d.Acts)
              Show-ScanData $d },
            { & $global:Shot 'state_pressure' },
            { $d = $global:RealData.PSObject.Copy(); $d.Pend = @(); $d.Acts = @(); $d.Bloat = @(); $d.Notes = @([pscustomobject]@{ Tone = 'ok'; Text = 'No problems found in the memory numbers.' }); Show-ScanData $d },
            { & $global:Shot 'state_lean'; "LEAN: button=[$($u.BtnReview.Content)] enabled=$($u.BtnReview.IsEnabled) findings=$($u.ListFindings.Children.Count)" | Out-File (Join-Path $OutDir summary.txt) -Append },
            { $script:Managed = $true; Update-Banner; Show-ScanData $global:RealData },
            { & $global:Shot 'state_managed'; "MANAGED: ready rows=$(@($script:App.Rows | Where-Object CanSelect).Count) button=[$($u.BtnReview.Content)]" | Out-File (Join-Path $OutDir summary.txt) -Append
              $script:Managed = $false; Update-Banner; Show-ScanData $global:RealData },
            # Real round trip through the window's worker path, on a scratch HKCU value and a temporary undo log only.
            {
                $global:RtDir = Join-Path ([IO.Path]::GetTempPath()) ('ramaltman_rt_' + [guid]::NewGuid().ToString('N'))
                New-Item -ItemType Directory -Path $global:RtDir -Force | Out-Null
                $global:RtLog = Join-Path $global:RtDir 'undo-log.json'
                New-Item -Path 'HKCU:\Software\RamAltmanSmoke\K' -Force | Out-Null
                Set-ItemProperty -Path 'HKCU:\Software\RamAltmanSmoke\K' -Name V -Value 5 -Type DWord
                $script:LogPath = $global:RtLog
                $env:RAMALTMAN_SMOKE = 'roundtrip'; $env:RAMALTMAN_SMOKE_LOG = $global:RtLog
                $tw = New-Reg 'smoke:rt' 'Smoke' 'Low' 'Smoke scratch value' 'HKCU:\Software\RamAltmanSmoke\K' 'V' 1
                $script:App.Rows = @([pscustomobject]@{ IsSelected = $true; CanSelect = $true; Id = $tw.Id; Desc = $tw.Desc; Loses = ''; Risk = 'Low'; RiskText = 'Low'; Status = 'Ready'; Tweak = $tw })
                Invoke-GuiApply
            },
            { if ($script:App.Job) { 'wait' } },
            {
                $v = (Get-ItemProperty 'HKCU:\Software\RamAltmanSmoke\K').V
                $logged = (Test-Path $global:RtLog) -and ((Get-Content $global:RtLog -Raw) -match 'smoke:rt')
                $note = @($u.GridResults.ItemsSource)[0].Note
                $global:RtApply = "ROUNDTRIP apply: value=$v (want 1) logged=$logged note=[$note]"
                Invoke-GuiUndo
            },
            { if ($script:App.Job) { 'wait' } },
            { if ($script:App.Job) { 'wait' } },
            {
                $v = (Get-ItemProperty 'HKCU:\Software\RamAltmanSmoke\K').V
                $real = Join-Path $env:LOCALAPPDATA 'RamAltman\undo-log.json'
                @($global:RtApply, "ROUNDTRIP undo: value=$v (want 5) tempLogCleared=$(-not (Test-Path $global:RtLog)) step=$($script:App.Step) realLogExists=$(Test-Path $real)") | Out-File (Join-Path $OutDir summary.txt) -Append
                Remove-Item 'HKCU:\Software\RamAltmanSmoke' -Recurse -Force -ErrorAction SilentlyContinue
                Remove-Item $global:RtDir -Recurse -Force -ErrorAction SilentlyContinue
            },
            {
                $d = $script:App.Data
                @("verdict: $($u.TxtVerdict.Text)", "sub: $($u.TxtVerdictSub.Text)", "review button: $($u.BtnReview.Content)", "rows: $($script:App.Rows.Count) ticked: $(@($script:App.Rows | Where-Object IsSelected).Count)",
                  "findings: $($u.ListFindings.Children.Count)", "done title: $($u.TxtDoneTitle.Text)", "confirm text starts: $(([string]$global:LastConfirm).Split("`n")[0])", "fail: $($d.Fail -join '; ')",
                  "log:", $u.TxtLog.Text) | Out-File (Join-Path $OutDir summary.txt) -Append
                $global:SmokeWin.Close()
            }
        )
        if ($global:Stage -lt $steps.Count) { $r = & $steps[$global:Stage]; if ($r -ne 'wait') { $global:Stage++ } }
    })
    $t.Start()
}
try { Invoke-Gui } finally { $env:RAMALTMAN_SMOKE = $null; $env:RAMALTMAN_SMOKE_LOG = $null; Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host "Screenshots and summary in $OutDir"
Get-Content (Join-Path $OutDir summary.txt)
