#Requires -Version 5.1
<#
.SYNOPSIS
  RamAltman - find what actually slows Windows down, change only what is safe, undo everything.
.DESCRIPTION
  (no switch) the RamAltman window: guided check-up (Check, Review, Done) plus Advanced options. Same as -Gui.
  -Menu      the text menu: report, apply, pick changes, remove preinstalled apps, undo, save report.
  -Scan      read-only report: memory pressure, top RAM users, startup items, available tweaks, security checks.
  -Report    same report, also saved as a text file under %LOCALAPPDATA%\RamAltman\reports.
  -Support   like -Report, plus the undo log, for sharing when asking for help (nothing is uploaded).
  -Apply     preview, confirm, then apply reversible tweaks. Needs admin for system-wide ones (use RamAltman.cmd).
  -Yes       with -Apply: skip prompts, Low-risk tweaks only (unless -Only names ids).
  -Only      limit -Apply to these tweak ids (see ids in -Scan output).
  -Undo      restore every value changed by -Apply, from the undo log.
  -Selftest  prove apply/undo round-trips and that -Scan writes nothing (uses a scratch registry key).
  No network, no telemetry, no downloads. It never kills processes or deletes files.
#>
[CmdletBinding()]
param([switch]$Gui, [switch]$Menu, [switch]$Lib, [string]$Worker, [string]$JobDir, [switch]$Scan, [switch]$Report, [switch]$Support, [switch]$Apply, [switch]$Undo, [switch]$Selftest, [switch]$Yes, [string[]]$Only)

if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { Write-Host 'PowerShell is in a restricted language mode (policy/AppLocker). RamAltman cannot run here.' -ForegroundColor Red; exit 2 }
$script:WantGui = $Gui -or -not ($Menu -or $Lib -or $Worker -or $Scan -or $Report -or $Support -or $Apply -or $Undo -or $Selftest)
# A 32-bit PowerShell on 64-bit Windows would have its HKLM writes silently redirected, and WPF needs an STA thread: rerun natively.
$need64 = [Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess
$needSta = $script:WantGui -and [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA'
if (($need64 -or $needSta) -and $PSCommandPath) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', $PSCommandPath)
    foreach ($k in $PSBoundParameters.Keys) { $v = $PSBoundParameters[$k]; if ($v -is [switch]) { if ($v) { $a += "-$k" } } else { $a += "-$k"; $a += ($v -join ',') } }
    $exe = if ($need64) { "$env:windir\sysnative\WindowsPowerShell\v1.0\powershell.exe" } else { "$PSHOME\powershell.exe" }
    & $exe @a
    exit $LASTEXITCODE
}
$ErrorActionPreference = 'Stop'
$script:Version = '1.0.0'
$script:Build = [int][Environment]::OSVersion.Version.Build
$script:OsName = 'Windows'
$script:Managed = $false        # domain-joined or MDM-enrolled: report-only
$script:UserMismatch = $false   # elevated as a different account than the signed-in user
$script:Fail = @()
$script:Dir     = Join-Path $env:LOCALAPPDATA 'RamAltman'
$script:LogPath = Join-Path $script:Dir 'undo-log.json'
$script:IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$script:Log     = $null
$script:MemIdx  = $null
$script:EnginePath = $MyInvocation.MyCommand.Path   # the GUI's scan worker loads this same file with -Lib
$script:LogSink = $null

# One output sink: the console, or the window's activity log when the GUI sets LogSink.
function Say($m, $c = 'Gray') { if ($script:LogSink) { & $script:LogSink $m $c } else { Write-Host $m -ForegroundColor $c } }
function Format-Count($n, $word, $plural) { if (-not $plural) { $plural = $word + 's' }; "$n " + $(if ($n -eq 1) { $word } else { $plural }) }
function Set-EngineState($managed, $mismatch, $build, $osName) { $script:Managed = $managed; $script:UserMismatch = $mismatch; $script:Build = $build; $script:OsName = $osName }
function Ask($q) { if ($Yes) { return $true }; return ((Read-Host "$q [y/N]") -match '^(y|yes)$') }

# ---------- registry helpers ----------
function Get-RegVal($p, $n) { try { (Get-ItemProperty -LiteralPath $p -Name $n -ErrorAction Stop).$n } catch { $null } }
function Get-RegKind($p, $n) { try { (Get-Item -LiteralPath $p -ErrorAction Stop).GetValueKind($n).ToString() } catch { $null } }
function Test-Same($a, $b) { if ($a -is [array] -or $b -is [array]) { return ((@($a) -join ',') -eq (@($b) -join ',')) }; return ($a -eq $b) }

# ---------- tweak model: Reg | Svc | Task ----------
function New-Reg($id, $cat, $risk, $desc, $path, $name, $val, $type = 'DWord', $check = $null) {
    [pscustomobject]@{ Id = $id; Cat = $cat; Risk = $risk; Desc = $desc; Kind = 'Reg'; Admin = ($path -like 'HKLM:*'); Path = $path; Name = $name; Value = $val; Type = $type; Check = $check }
}
function New-Svc($id, $desc, $name) { [pscustomobject]@{ Id = $id; Cat = 'Services'; Risk = 'Low'; Desc = $desc; Kind = 'Svc'; Admin = $true; Name = $name } }
function New-Task($id, $desc, $tp, $name) { [pscustomobject]@{ Id = $id; Cat = 'Telemetry'; Risk = 'Low'; Desc = $desc; Kind = 'Task'; Admin = $true; TaskPath = $tp; Name = $name } }

function Get-Block($t) {
    if ($script:Managed) { return 'managed PC: report-only' }
    if ($t.Admin -and -not $script:IsAdmin) { return 'needs admin' }
    if ($script:UserMismatch -and $t.Kind -eq 'Reg' -and $t.Path -like 'HKCU:*') { return 'elevated as a different account than the signed-in user' }
    return $null
}
# What you give up, shown before you agree. Anything not listed says "nothing you will notice", so keep this honest.
$script:Loses = @{
    'bg:apps' = 'Store apps (Mail, Phone Link, etc.) stop updating and notifying while closed.'
    'bg:gamedvr' = 'Background game recording (Win+Alt+R clips) stops.'
    'bg:appcapture' = 'Game Bar capture stops.'
    'bg:widgets' = 'The Widgets button and news/weather panel are hidden.'
    'bg:chat' = 'The Chat/Teams taskbar button is hidden.'
    'bg:bingsearch' = 'Start menu search no longer shows web suggestions.'
    'bg:activity' = 'Timeline / activity history stops syncing across devices.'
    'bg:do-p2p' = 'Windows Update cannot borrow downloads from other PCs on your network.'
    'bg:adid' = 'Ads shown in apps become less personalised (not fewer).'
    'svc:MapsBroker' = 'Offline map updates only happen when an app asks for them.'
    'svc:WerSvc' = 'Windows no longer offers to send crash reports to Microsoft.'
    'edge:startboost' = 'Edge opens a little slower.'
    'edge:bgmode' = 'Edge notifications/extensions stop after you close it.'
    'ui:transparency' = 'Windows looks flatter (no translucent taskbar/Start).'
}
function Get-Loses($t) {
    if ($t.Id -like 'startup:*') { return 'It will not start by itself: launch it when you need it (anything it does in the background, such as syncing or updates, waits until you open it).' }
    $base = if ($script:Loses.ContainsKey($t.Id)) { $script:Loses[$t.Id] } else { 'Nothing else you will notice.' }
    # Policy keys make Windows Settings / Edge show "managed by your organization". Harmless, but it looks alarming, so say so.
    if ($t.Kind -eq 'Reg' -and $t.Path -like '*\Policies\*') { $base += " Settings or Edge may then say 'managed by your organization'; that goes away when you undo this." }
    $base
}

# Read-only task state through the Task Scheduler COM API: ~8 ms a task instead of ~1 s for Get-ScheduledTask (8 tasks = 8 s of every scan).
# A missing task counts as nothing to do; any other COM error falls back to the cmdlet so the answer never changes.
function Test-TaskEnabled($path, $name) {
    try {
        if (-not $script:TaskSvc) { $script:TaskSvc = New-Object -ComObject Schedule.Service; $script:TaskSvc.Connect() }
        $folder = $path.TrimEnd('\'); if (-not $folder) { $folder = '\' }
        return [bool]$script:TaskSvc.GetFolder($folder).GetTask($name).Enabled
    } catch [System.IO.FileNotFoundException] { return $false }
    catch {
        $k = Get-ScheduledTask -TaskPath $path -TaskName $name -ErrorAction SilentlyContinue
        return [bool]($k -and "$($k.State)" -ne 'Disabled')
    }
}

function Test-Pending($t) {
    switch ($t.Kind) {
        'Reg' {
            $v = Get-RegVal $t.Path $t.Name
            if ($t.Check -eq 'StartupOff') { return -not ($null -ne $v -and ($v[0] -band 1)) }
            return -not (Test-Same $v $t.Value)
        }
        'Svc' { $s = Get-Service -Name $t.Name -ErrorAction SilentlyContinue; return [bool]($s -and "$($s.StartType)" -eq 'Automatic') }
        'Task' { return Test-TaskEnabled $t.TaskPath $t.Name }
    }
}

# Everything needed to restore, captured BEFORE the write. Self-contained so -Undo needs no catalog.
function Get-Prior($t) {
    switch ($t.Kind) {
        'Reg' {
            $kind = Get-RegKind $t.Path $t.Name
            return @{ Kind = 'Reg'; Path = $t.Path; Name = $t.Name; KeyExisted = (Test-Path -LiteralPath $t.Path); Existed = ($null -ne $kind); PriorKind = $kind; PriorValue = (Get-RegVal $t.Path $t.Name) }
        }
        'Svc' {
            $s = Get-Service -Name $t.Name
            $d = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Services\$($t.Name)" 'DelayedAutostart'
            return @{ Kind = 'Svc'; Name = $t.Name; PriorStart = "$($s.StartType)"; Delayed = ($d -eq 1) }
        }
        'Task' {
            $k = Get-ScheduledTask -TaskPath $t.TaskPath -TaskName $t.Name
            return @{ Kind = 'Task'; TaskPath = $t.TaskPath; Name = $t.Name; WasEnabled = ("$($k.State)" -ne 'Disabled') }
        }
    }
}

function Set-Tweak($t) {
    switch ($t.Kind) {
        'Reg' {
            if (-not (Test-Path -LiteralPath $t.Path)) { New-Item -Path $t.Path -Force | Out-Null }
            New-ItemProperty -LiteralPath $t.Path -Name $t.Name -Value $t.Value -PropertyType $t.Type -Force | Out-Null
        }
        'Svc' { Set-Service -Name $t.Name -StartupType Manual }   # Manual, never Disabled: Windows still starts it on demand
        'Task' { Disable-ScheduledTask -TaskPath $t.TaskPath -TaskName $t.Name | Out-Null }
    }
}

function Undo-Entry($e) {
    switch ($e.Kind) {
        'Reg' {
            if ($e.Existed) {
                $v = $e.PriorValue
                switch ($e.PriorKind) {
                    'Binary' { $v = [byte[]]@($v) }
                    'DWord' { $v = [int]$v }
                    'QWord' { $v = [long]$v }
                    'MultiString' { $v = [string[]]@($v) }
                }
                if (-not (Test-Path -LiteralPath $e.Path)) { New-Item -Path $e.Path -Force | Out-Null }
                New-ItemProperty -LiteralPath $e.Path -Name $e.Name -Value $v -PropertyType $e.PriorKind -Force | Out-Null
            } else {
                Remove-ItemProperty -LiteralPath $e.Path -Name $e.Name -ErrorAction SilentlyContinue
                # shortcut: removes only the leaf key we created, not created parents; fine for the keys in this catalog
                if (-not $e.KeyExisted -and (Test-Path -LiteralPath $e.Path)) {
                    $k = Get-Item -LiteralPath $e.Path
                    if ($k.ValueCount -eq 0 -and $k.SubKeyCount -eq 0) { Remove-Item -LiteralPath $e.Path }
                }
            }
        }
        'Svc' {
            if ($e.Delayed) { & sc.exe config $e.Name start= delayed-auto | Out-Null; if ($LASTEXITCODE -ne 0) { throw "sc.exe failed ($LASTEXITCODE)" } }
            else { Set-Service -Name $e.Name -StartupType $e.PriorStart }
        }
        'Task' { if ($e.WasEnabled) { Enable-ScheduledTask -TaskPath $e.TaskPath -TaskName $e.Name | Out-Null } }
    }
}

# ---------- undo log ----------
function Load-Log {
    if (Test-Path -LiteralPath $script:LogPath) {
        $j = Get-Content -LiteralPath $script:LogPath -Raw | ConvertFrom-Json
        $script:Log = @{ Baseline = $j.Baseline; Entries = [System.Collections.ArrayList]@($j.Entries | Where-Object { $_ }) }
    } else { $script:Log = @{ Baseline = $null; Entries = (New-Object System.Collections.ArrayList) } }
}
function Save-Log {
    $d = Split-Path $script:LogPath
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    $script:Log['Version'] = 1   # schema version, so a later release can still read and undo this log
    ConvertTo-Json -InputObject $script:Log -Depth 6 | Set-Content -LiteralPath $script:LogPath -Encoding UTF8
}

# Returns $null on success, an error string on failure (and rolls the single tweak back).
function Invoke-Tweak($t) {
    $prior = Get-Prior $t
    $prior.Id = $t.Id; $prior.Time = (Get-Date).ToString('s')
    # Record BEFORE writing: a crash or power loss mid-change must still leave something to undo.
    try { [void]$script:Log.Entries.Add($prior); Save-Log }
    catch { $script:Log.Entries.Remove($prior); return "cannot write undo log, change not made: $($_.Exception.Message)" }
    try { Set-Tweak $t; if (Test-Pending $t) { throw 'Windows did not accept the change' } }
    catch { $err = $_.Exception.Message; try { Undo-Entry ([pscustomobject]$prior) } catch { }; $script:Log.Entries.Remove($prior); Save-Log; return $err }
    return $null
}

function Invoke-UndoAll {
    if ($script:Log.Entries.Count -eq 0) { Say 'Nothing to undo: no undo log entries.' Yellow; return 0 }
    $left = New-Object System.Collections.ArrayList; $ok = 0
    for ($i = $script:Log.Entries.Count - 1; $i -ge 0; $i--) {
        $e = $script:Log.Entries[$i]
        try { Undo-Entry $e; $ok++; Say "  restored  $($e.Id)" Green }
        catch { [void]$left.Insert(0, $e); Say "  FAILED    $($e.Id): $($_.Exception.Message)" Red }
    }
    if ($left.Count -eq 0) {
        $done = $script:LogPath -replace '\.json$', ("." + (Get-Date -Format 'yyyyMMdd-HHmmss') + ".done.json")
        Move-Item -LiteralPath $script:LogPath -Destination $done -Force
    } else { $script:Log.Entries = $left; Save-Log }
    Say "Restored $ok, failed $($left.Count). Service/startup changes may need a reboot to show." White
    return $left.Count
}

# ---------- measurements ----------
function Get-MemInfo {
    $os = Get-CimInstance Win32_OperatingSystem
    $m = [ordered]@{ TotalGB = $os.TotalVisibleMemorySize / 1MB; AvailGB = $os.FreePhysicalMemory / 1MB
        CommitGB = ($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / 1MB; CommitLimitGB = $os.TotalVirtualMemorySize / 1MB
        StandbyGB = $null; NonpagedGB = $null; PagesIn = $null; Procs = @(Get-Process).Count; InstalledGB = $null; Slots = $null; SlotsUsed = $null }
    try {   # raw WMI counters, two samples 1s apart: works on every Windows language (Get-Counter paths are localized)
        $a = Get-CimInstance Win32_PerfRawData_PerfOS_Memory; Start-Sleep -Milliseconds 1000; $b = Get-CimInstance Win32_PerfRawData_PerfOS_Memory
        $m.StandbyGB = ($b.StandbyCacheCoreBytes + $b.StandbyCacheNormalPriorityBytes + $b.StandbyCacheReserveBytes) / 1GB
        $m.NonpagedGB = $b.PoolNonpagedBytes / 1GB
        $dt = ($b.Timestamp_Sys100NS - $a.Timestamp_Sys100NS) / $a.Frequency_Sys100NS
        $d = [double]$b.PagesInputPersec - [double]$a.PagesInputPersec
        if ($dt -gt 0 -and $d -ge 0) { $m.PagesIn = $d / $dt }
    } catch { }
    try {
        $mods = @(Get-CimInstance Win32_PhysicalMemory)
        if ($mods.Count) { $m.InstalledGB = ($mods | Measure-Object Capacity -Sum).Sum / 1GB; $m.SlotsUsed = $mods.Count }
        $m.Slots = (Get-CimInstance Win32_PhysicalMemoryArray | Measure-Object MemoryDevices -Sum).Sum
    } catch { }
    [pscustomobject]$m
}
function Get-MemIndex {
    if (-not $script:MemIdx) {
        $script:MemIdx = @{}
        Get-Process | Group-Object { $_.Name.ToLower() } | ForEach-Object { $script:MemIdx[$_.Name] = [math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB) }
    }
    $script:MemIdx
}
# People recognise "EPSON Status Monitor 3", not "EPSDNMON": read the product's own description from the program file.
function Get-FriendlyName($name, $cmd) {
    try {
        if ($cmd -match '^\s*"([^"]+)"') { $p = $matches[1] } elseif ($cmd -match '^\s*(.+?\.exe)') { $p = $matches[1] } else { $p = $cmd }
        $p = [Environment]::ExpandEnvironmentVariables("$p".Trim())
        if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) {
            $v = (Get-Item -LiteralPath $p).VersionInfo
            $d = "$($v.FileDescription)".Trim(); if (-not $d) { $d = "$($v.ProductName)".Trim() }
            $short = ($name -split '\\')[0] -replace '\.lnk$', ''
            $d = ($d -replace '\s*-?\s*https?://\S*', '').Trim()
            # The raw name only helps when it adds something: not when the description already contains it or it is an opaque id.
            if ($d -and ($d.ToLower().Contains($short.ToLower()) -or $short.Length -gt 24)) { return $d }
            if ($d) { return "$d ($short)" }
            return $short
        }
    } catch { }
    ($name -split '\\')[0] -replace '\.lnk$', ''
}

function Get-ExeName($cmd) {
    if ($cmd -match '^\s*"([^"]+)"') { $p = $matches[1] } elseif ($cmd -match '^\s*(.+?\.exe)') { $p = $matches[1] } else { return $null }
    [IO.Path]::GetFileNameWithoutExtension($p).ToLower()
}

# ---------- startup items (same switch Task Manager uses: Explorer\StartupApproved) ----------
# Only apps on this list are ever touched; everything else is reported for manual review.
$script:Defer = [ordered]@{
    '^Steam$' = 'Low'; '(?i)discord' = 'Low'; '(?i)spotify' = 'Low'; '(?i)epicgames' = 'Low'; '(?i)^ms-teams|^teams' = 'Low'; '(?i)skype' = 'Low'
    '(?i)adobe|ccxprocess' = 'Low'; '(?i)itunes' = 'Low'; '^EPSDNMON$|^EPPCCMON$|^EPLTarget' = 'Low'; '(?i)MicrosoftEdgeAutoLaunch' = 'Low'
    '(?i)^EEventManager|zoom|ccleaner|jusched|java ?update|phonebox|yourphone|phonelink' = 'Low'
    '(?i)plex media server' = 'Med'
}
function Get-DeferRisk($name) { foreach ($k in $script:Defer.Keys) { if ($name -match $k) { return $script:Defer[$k] } }; return $null }

function Get-StartupItems {
    $cv = 'Software\Microsoft\Windows\CurrentVersion'
    $src = @(
        @{ Run = "HKCU:\$cv\Run"; App = "HKCU:\$cv\Explorer\StartupApproved\Run"; Admin = $false },
        @{ Run = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run"; App = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"; Admin = $true },
        @{ Run = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"; App = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32"; Admin = $true })
    $items = @()
    foreach ($s in $src) {
        if (-not (Test-Path -LiteralPath $s.Run)) { continue }
        (Get-ItemProperty -LiteralPath $s.Run).PSObject.Properties | Where-Object { $_.Name -notin 'PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider' } |
            ForEach-Object { $items += [pscustomobject]@{ Name = $_.Name; Cmd = "$($_.Value)"; App = $s.App; Admin = $s.Admin } }
    }
    $ws = $null
    foreach ($f in @(@{ P = [Environment]::GetFolderPath('Startup'); Admin = $false; App = "HKCU:\$cv\Explorer\StartupApproved\StartupFolder" },
                     @{ P = [Environment]::GetFolderPath('CommonStartup'); Admin = $true; App = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder" })) {
        if (-not $f.P -or -not (Test-Path -LiteralPath $f.P)) { continue }
        Get-ChildItem -LiteralPath $f.P -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
            $cmd = $_.FullName
            if ($_.Extension -eq '.lnk') { if (-not $ws) { $ws = New-Object -ComObject WScript.Shell }; $cmd = $ws.CreateShortcut($_.FullName).TargetPath }
            $items += [pscustomobject]@{ Name = $_.Name; Cmd = $cmd; App = $f.App; Admin = $f.Admin }
        }
    }
    $mem = Get-MemIndex
    foreach ($i in $items) {
        $v = Get-RegVal $i.App $i.Name
        $i | Add-Member Enabled (-not ($null -ne $v -and ($v[0] -band 1)))
        $exe = Get-ExeName $i.Cmd
        $i | Add-Member MemMB ($(if ($exe -and $mem.ContainsKey($exe)) { $mem[$exe] } else { 0 }))
        $i | Add-Member Risk (Get-DeferRisk $i.Name)
        $i | Add-Member Display (Get-FriendlyName $i.Name $i.Cmd)
    }
    $items
}

function Get-Catalog {
    $cv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'
    $c = @()
    foreach ($i in Get-StartupItems) {
        if ($i.Risk -and $i.Enabled) {
            $c += New-Reg ("startup:" + $i.Name) 'Startup' $i.Risk "Stop '$($i.Display)' starting with Windows (open it yourself when needed)" $i.App $i.Name ([byte[]](3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) 'Binary' 'StartupOff'
        }
    }
    $c += New-Svc 'svc:DiagTrack' 'Windows usage-data service (telemetry): start only when needed' 'DiagTrack'
    $c += New-Svc 'svc:dmwappushservice' 'Telemetry helper service: start only when needed' 'dmwappushservice'
    $c += New-Svc 'svc:MapsBroker' 'Offline Maps updater: start only when needed' 'MapsBroker'
    $c += New-Task 'task:appraiser' 'Scheduled app-compatibility data collection (telemetry)' '\Microsoft\Windows\Application Experience\' 'Microsoft Compatibility Appraiser'
    $c += New-Task 'task:pdu' 'Scheduled program-usage data collection (telemetry)' '\Microsoft\Windows\Application Experience\' 'ProgramDataUpdater'
    $c += New-Task 'task:ceip' 'Scheduled usage-data upload (Customer Experience Program)' '\Microsoft\Windows\Customer Experience Improvement Program\' 'Consolidator'
    $c += New-Task 'task:usbceip' 'Scheduled USB-device usage data collection' '\Microsoft\Windows\Customer Experience Improvement Program\' 'UsbCeip'
    $c += New-Reg 'bg:gamedvr' 'Background' 'Low' 'Turn off background game recording (Game DVR)' 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0
    $c += New-Reg 'bg:appcapture' 'Background' 'Low' 'Turn off Game Bar screen capture' "$cv\GameDVR" 'AppCaptureEnabled' 0
    $c += New-Reg 'bg:apps' 'Background' 'Med' 'Stop Store apps running in the background' "$cv\BackgroundAccessApplications" 'GlobalUserDisabled' 1
    $c += New-Reg 'bg:widgets' 'Background' 'Low' 'Hide the Widgets button and stop its background process (some Windows builds block this)' "$cv\Explorer\Advanced" 'TaskbarDa' 0
    $c += New-Reg 'bg:suggest1' 'Background' 'Low' 'No app suggestions or ads in the Start menu' "$cv\ContentDeliveryManager" 'SystemPaneSuggestionsEnabled' 0
    $c += New-Reg 'bg:suggest2' 'Background' 'Low' 'No promoted tips on the lock screen and in Settings' "$cv\ContentDeliveryManager" 'SubscribedContent-338388Enabled' 0
    $c += New-Reg 'bg:do-p2p' 'Background' 'Low' 'Get Windows updates from Microsoft only, not by sharing with other PCs' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0
    $c += New-Reg 'bg:adid' 'Background' 'Low' 'Turn off the advertising ID apps use to profile you' "$cv\AdvertisingInfo" 'Enabled' 0
    $c += New-Reg 'bg:tailored' 'Background' 'Low' 'No tips or ads based on your diagnostic data' "$cv\Privacy" 'TailoredExperiencesWithDiagnosticDataEnabled' 0
    $c += New-Reg 'bg:siuf' 'Background' 'Low' 'No Windows feedback pop-ups' 'HKCU:\Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0
    $c += New-Reg 'bg:bingsearch' 'Background' 'Low' 'Start menu search looks on this PC only (no Bing web results)' 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1
    $c += New-Reg 'bg:silentapps' 'Background' 'Low' 'Stop Windows installing promoted apps without asking' "$cv\ContentDeliveryManager" 'SilentInstalledAppsEnabled' 0
    $c += New-Reg 'bg:preinstall' 'Background' 'Low' 'Stop removed preinstalled apps from coming back' "$cv\ContentDeliveryManager" 'PreInstalledAppsEnabled' 0
    $c += New-Reg 'bg:softland' 'Background' 'Low' 'No "get the most out of Windows" reminders' "$cv\ContentDeliveryManager" 'SoftLandingEnabled' 0
    $c += New-Reg 'bg:suggest3' 'Background' 'Low' 'No suggested content in Settings' "$cv\ContentDeliveryManager" 'SubscribedContent-338389Enabled' 0
    $c += New-Reg 'bg:chat' 'Background' 'Low' 'Hide the Chat/Teams taskbar button (some Windows builds block this)' "$cv\Explorer\Advanced" 'TaskbarMn' 0
    $c += New-Reg 'bg:activity' 'Background' 'Low' 'Turn off Activity History' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableActivityFeed' 0
    $c += New-Reg 'priv:telemetry' 'Telemetry' 'Med' 'Send Microsoft the least diagnostic data your Windows edition allows' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0
    $c += New-Reg 'ui:transparency' 'Visual' 'Med' 'Turn off transparency effects (less work for the graphics chip; looks flatter)' "$cv\Themes\Personalize" 'EnableTransparency' 0
    $c += New-Svc 'svc:WerSvc' 'Crash-report service: start only when needed' 'WerSvc'
    $c += New-Task 'task:wer' 'Scheduled crash-report upload' '\Microsoft\Windows\Windows Error Reporting\' 'QueueReporting'
    $c += New-Task 'task:siuf1' 'Scheduled feedback requests' '\Microsoft\Windows\Feedback\Siuf\' 'DmClient'
    $c += New-Task 'task:siuf2' 'Scheduled feedback survey downloads' '\Microsoft\Windows\Feedback\Siuf\' 'DmClientOnScenarioDownload'
    $c += New-Task 'task:startupapp' 'Scheduled startup-app data scan (telemetry)' '\Microsoft\Windows\Application Experience\' 'StartupAppTask'
    $c += New-Reg 'edge:startboost' 'Browser' 'Med' "Stop Edge preloading itself when you sign in (startup boost)" 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0
    $c += New-Reg 'edge:bgmode' 'Browser' 'Med' "Stop Edge running in the background after you close it" 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0
    $min = @{ 'bg:widgets' = 22000; 'bg:chat' = 22000 }   # Windows 11-only settings
    if (Get-RegVal 'HKLM:\SOFTWARE\Microsoft\WindowsSelfHost\Applicability' 'BranchName') { $c = @($c | Where-Object { $_.Id -ne 'priv:telemetry' }) }   # Insider builds require Optional diagnostic data
    # same startup name can appear in two sources
    $c | Group-Object Id | ForEach-Object { $_.Group[0] } | Where-Object { -not $min.ContainsKey($_.Id) -or $script:Build -ge $min[$_.Id] }
}

# ---------- read-only security checks ----------
function Get-HardenChecks {
    $r = @()
    function Chk($name, [scriptblock]$sb) {
        try { $o = & $sb; $script:r += [pscustomobject]@{ Name = $name; Ok = $o[0]; Detail = $o[1] } }
        catch { $script:r += [pscustomobject]@{ Name = $name; Ok = $null; Detail = 'unknown (run as admin for this check)' } }
    }
    $script:r = @()
    Chk 'Defender real-time protection' { $v = (Get-MpComputerStatus).RealTimeProtectionEnabled; @($v, $(if ($v) { 'on' } else { 'OFF' })) }
    Chk 'Defender PUA (unwanted app) blocking' { $v = (Get-MpPreference).PUAProtection; @(($v -eq 1), $(if ($v -eq 1) { 'on' } else { 'off: enable in Windows Security > Reputation-based protection' })) }
    Chk 'Firewall' { $off = @(Get-NetFirewallProfile | Where-Object { -not $_.Enabled } | ForEach-Object Name); @(($off.Count -eq 0), $(if ($off.Count) { 'OFF for: ' + ($off -join ', ') } else { 'on' })) }
    Chk 'Old file sharing (SMB1)' { $v = (Get-SmbServerConfiguration).EnableSMB1Protocol; @((-not $v), $(if ($v) { 'ON: old and insecure, turn it off in Windows Features' } else { 'off (good)' })) }
    Chk 'User Account Control (UAC)' { $v = Get-RegVal 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA'; @(($v -eq 1), $(if ($v -eq 1) { 'on' } else { 'OFF' })) }
    Chk 'Remote Desktop' { $v = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'; @(($v -eq 1), $(if ($v -eq 1) { 'off (good unless you use it)' } else { 'ENABLED: only keep if you need it' })) }
    Chk 'BitLocker/device encryption on C:' { if (-not $script:IsAdmin) { throw 'needs admin' }; $v = (Get-BitLockerVolume -MountPoint $env:SystemDrive).ProtectionStatus; @(("$v" -eq 'On'), "$v") }
    Chk 'Secure Boot' { $v = Confirm-SecureBootUEFI; @($v, $(if ($v) { 'on' } else { 'OFF' })) }
    $script:r
}

# ---------- preinstalled apps (per-user removal; reinstallable from the Microsoft Store) ----------
# Xbox/Gaming apps are deliberately NOT listed: removing them can break Game Pass and some games.
$script:Bloat = 'Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.GetHelp', 'Microsoft.Getstarted', 'Microsoft.MicrosoftSolitaireCollection', 'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo',
    'Clipchamp.Clipchamp', 'Microsoft.MicrosoftOfficeHub', 'Microsoft.WindowsFeedbackHub', 'Microsoft.Todos', 'Microsoft.PowerAutomateDesktop', 'MicrosoftTeams', 'MSTeams', 'Microsoft.YourPhone', 'Microsoft.549981C3F5F10'
# The names people see in Start, for the package names above.
$script:BloatNames = @{ 'Microsoft.BingNews' = 'News'; 'Microsoft.BingWeather' = 'Weather'; 'Microsoft.GetHelp' = 'Get Help'; 'Microsoft.Getstarted' = 'Tips'
    'Microsoft.MicrosoftSolitaireCollection' = 'Solitaire Collection'; 'Microsoft.ZuneMusic' = 'Media Player'; 'Microsoft.ZuneVideo' = 'Movies & TV'; 'Clipchamp.Clipchamp' = 'Clipchamp'
    'Microsoft.MicrosoftOfficeHub' = 'Microsoft 365 (Office) app'; 'Microsoft.WindowsFeedbackHub' = 'Feedback Hub'; 'Microsoft.Todos' = 'Microsoft To Do'; 'Microsoft.PowerAutomateDesktop' = 'Power Automate'
    'MicrosoftTeams' = 'Teams (personal)'; 'MSTeams' = 'Teams'; 'Microsoft.YourPhone' = 'Phone Link'; 'Microsoft.549981C3F5F10' = 'Cortana' }
function Get-BloatApps { @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $script:Bloat -contains $_.Name } | Sort-Object Name) }

function Read-Numbers($prompt, $count) {
    $sel = Read-Host $prompt
    if (-not $sel) { return @() }
    if ($sel.Trim().ToLower() -eq 'a') { return @(0..($count - 1)) }
    @($sel -split '[,\s]+' | Where-Object { $_ -match '^\d+$' -and [int]$_ -ge 1 -and [int]$_ -le $count } | ForEach-Object { [int]$_ - 1 })
}

# ---------- scan ----------
function Get-Safe($name, [scriptblock]$sb) { try { & $sb } catch { $script:Fail += "$name ($($_.Exception.Message))"; $null } }

function Get-ScanData {
    $script:Fail = @()
    $m = Get-Safe 'memory counters' { Get-MemInfo }
    $groups = @(Get-Safe 'process list' { Get-Process | Group-Object Name | ForEach-Object { [pscustomobject]@{ App = $_.Name; Procs = $_.Count; MB = [math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB) } } | Sort-Object MB -Descending } | Where-Object { $_ })
    # People know 'Brave Browser', not 'brave'. Only the top groups are looked up (reading a file description costs a few ms);
    # processes this account cannot open keep their raw name. Name stays the raw process name for matching.
    $sysNames = @{ svchost = 'Windows services (svchost)'; dwm = 'Desktop Window Manager'; explorer = 'Windows Explorer'; MsMpEng = 'Microsoft Defender'; Memory = 'Memory Compression (Windows)'; 'Memory Compression' = 'Memory Compression (Windows)'; System = 'Windows kernel (System)'; csrss = 'Windows client runtime (csrss)' }
    $i = 0
    foreach ($g in $groups) {
        $g | Add-Member -NotePropertyName Name -NotePropertyValue $g.App
        if ($i++ -ge 15) { continue }
        if ($sysNames.ContainsKey($g.Name)) { $g.App = $sysNames[$g.Name]; continue }
        try {
            $pr = Get-Process -Name $g.Name -ErrorAction Stop | Where-Object { $_.Path } | Select-Object -First 1
            # Windows' own programs all report the product "Microsoft Windows Operating System": use their file description then.
            $desc = @("$($pr.Product)", "$($pr.Description)") | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_.Length -le 40 -and $_ -notmatch '(?i)^microsoft.? windows.? operating system$' } | Select-Object -First 1
            if ($pr -and $desc) { $g.App = $desc }
        } catch { }
    }
    $items = @(Get-Safe 'startup items' { Get-StartupItems } | Where-Object { $_ })
    $cat = @(Get-Safe 'tweak catalog' { Get-Catalog } | Where-Object { $_ })
    $pend = @(Get-Safe 'tweak state' { foreach ($t in $cat) { try { if (Test-Pending $t) { $t } } catch { $script:Fail += "tweak $($t.Id) ($($_.Exception.Message))" } } } | Where-Object { $_ })
    $bl = @(Get-Safe 'preinstalled apps' { Get-BloatApps } | Where-Object { $_ })
    $checks = @(Get-Safe 'security checks' { Get-HardenChecks } | Where-Object { $_ })

    $commitPct = 0; $availPct = 100; $pressure = $false
    if ($m) {
        $commitPct = 100 * $m.CommitGB / $m.CommitLimitGB; $availPct = 100 * $m.AvailGB / $m.TotalGB
        # Pages Input/sec alone is noisy (every app/game launch spikes it), so it only counts together with low available RAM.
        $pressure = ($commitPct -ge 85) -or (($availPct -lt 10) -and ($m.PagesIn -gt 100))
    }
    $top = $groups | Where-Object { -not $sysNames.ContainsKey($_.Name) } | Select-Object -First 1   # never tell anyone to close Windows itself
    $pendStartup = @($pend | Where-Object { $_.Id -like 'startup:*' -and -not (Get-Block $_) })
    $lockedStartup = @($pend | Where-Object { $_.Id -like 'startup:*' -and (Get-Block $_) }).Count
    $startMB = 0
    foreach ($p in $pendStartup) { $i = $items | Where-Object { ('startup:' + $_.Name) -eq $p.Id } | Select-Object -First 1; if ($i) { $startMB += $i.MemMB } }
    $browsers = @($groups | Where-Object { $_.Name -match '^(brave|chrome|msedge|firefox|opera|vivaldi)$' -and $_.MB -gt 1500 })
    $pendLow = @($pend | Where-Object { $_.Risk -eq 'Low' -and $_.Id -notlike 'startup:*' -and -not (Get-Block $_) })

    # Ranked actions: what helps most first. Title + Detail so both the console and the window can render them.
    $acts = @()
    function Act($tone, $title, $detail) { [pscustomobject]@{ Tone = $tone; Title = $title; Detail = $detail } }
    if ($pressure -and $top) { $acts += Act 'warn' "Close or restart $($top.App)" ("It holds {0:N1} GB. One big app matters more than any tweak." -f ($top.MB / 1024)) }
    if ($pressure -and $m.Slots -and $m.SlotsUsed -and ($m.Slots -gt $m.SlotsUsed) -and ($m.TotalGB -le 16)) { $acts += Act 'warn' 'Adding RAM may help' "$($m.SlotsUsed) of $($m.Slots) memory slots are reported in use. Check your model's manual first: some laptops have soldered RAM." }
    foreach ($b in $browsers) { $acts += Act 'info' "Turn on Memory Saver in $($b.App)" ("It holds {0:N1} GB across {1} processes. RamAltman does not change browser settings." -f ($b.MB / 1024), $b.Procs) }
    if ($pendStartup.Count) { $acts += Act 'info' "$(Format-Count $pendStartup.Count 'startup app') can wait" ("They hold about $startMB MB right now and slow down sign-in. You can still open them yourself." + $(if ($lockedStartup) { " $lockedStartup more $(if ($lockedStartup -eq 1) { 'needs' } else { 'need' }) administrator rights." } else { '' })) }
    if ($pendLow.Count) { $acts += Act 'info' "$(Format-Count $pendLow.Count 'background feature') can be turned off" 'Telemetry, ads and background tasks. Small RAM effect, less background activity. All reversible.' }
    if ($bl.Count -and -not ($script:Managed -or $script:UserMismatch)) { $acts += Act 'info' "$(Format-Count $bl.Count 'preinstalled app') you may not use" "Remove $(if ($bl.Count -eq 1) { 'it' } else { 'them' }) from Advanced options. Not covered by Undo; reinstall from the Microsoft Store." }

    $notes = @()
    if ($m -and $m.InstalledGB) {
        $notes += [pscustomobject]@{ Tone = 'ok'; Text = ("{0:N1} GB installed, using {1} of {2}." -f $m.InstalledGB, $m.SlotsUsed, (Format-Count $m.Slots 'memory slot')) }
        if ($m.TotalGB -lt 0.9 * $m.InstalledGB) { $notes += [pscustomobject]@{ Tone = 'warn'; Text = ("Only {0:N1} of {1:N1} GB is usable. Usual causes: integrated graphics reserving memory, 32-bit Windows, a BIOS memory limit, or a 'maximum memory' setting in msconfig. Not changed by this tool." -f $m.TotalGB, $m.InstalledGB) } }
    }
    if ($m -and $null -ne $m.NonpagedGB -and ($m.NonpagedGB -gt 2 -or $m.NonpagedGB -gt 0.1 * $m.TotalGB)) { $notes += [pscustomobject]@{ Tone = 'warn'; Text = ("Kernel nonpaged pool is {0:N1} GB, unusually high. A driver (network, antivirus, VPN, virtualization) may be leaking; update drivers and re-check later. One reading is not proof." -f $m.NonpagedGB) } }
    $pf = Get-Safe 'pagefile' { $cs = Get-CimInstance Win32_ComputerSystem; $u = @(Get-CimInstance Win32_PageFileUsage); [pscustomobject]@{ Auto = $cs.AutomaticManagedPagefile; Count = $u.Count; MB = ($u | Measure-Object AllocatedBaseSize -Sum).Sum } }
    if ($pf -and $commitPct -ge 70 -and ($pf.Count -eq 0 -or (-not $pf.Auto -and $pf.MB -lt 2048))) { $notes += [pscustomobject]@{ Tone = 'warn'; Text = 'Commit is high and the pagefile is off or small. Running out of commit crashes apps: set the pagefile to "System managed size". Not changed by this tool.' } }
    $leaks = @(Get-Safe 'leak check' { Get-Process | Where-Object { $_.PrivateMemorySize64 -ge 1GB -and $_.Name -notmatch '^(brave|chrome|msedge|firefox|opera|vivaldi|Memory Compression)$' } | ForEach-Object {
        try { $d = ((Get-Date) - $_.StartTime).TotalDays } catch { $d = 0 }
        if ($d -ge 2) { [pscustomobject]@{ Name = $_.Name; MB = [math]::Round($_.PrivateMemorySize64 / 1MB); Days = [math]::Floor($d) } } } } | Where-Object { $_ })
    foreach ($l in $leaks) { $notes += [pscustomobject]@{ Tone = 'warn'; Text = ("{0} holds {1} MB of private memory after running {2} days. Restarting it usually frees that." -f $l.Name, $l.MB, $l.Days) } }
    if (-not ($notes | Where-Object { $_.Tone -eq 'warn' })) { $notes += [pscustomobject]@{ Tone = 'ok'; Text = 'No problems found in the memory numbers.' } }

    [pscustomobject]@{
        M = $m; Groups = $groups; Items = $items; Cat = $cat; Pend = $pend; Bloat = $bl; Checks = $checks; Fail = @($script:Fail)
        CommitPct = $commitPct; AvailPct = $availPct; Pressure = $pressure; Top = $top; Acts = $acts; Notes = $notes; Baseline = $script:Log.Baseline
    }
}

# Console rendering of Get-ScanData. The window renders the same object, so the two can never disagree.
function Invoke-Scan {
    $d = Get-ScanData
    $m = $d.M; $pend = $d.Pend; $cat = $d.Cat; $acts = $d.Acts
    Say ("`n== SUMMARY ==   RamAltman v{0} | {1} (build {2}) | {3}" -f $script:Version, $script:OsName, $script:Build, $(if ($script:IsAdmin) { 'admin' } else { 'standard user' })) Cyan
    if ($m) {
        $line = "  RAM health: {0}  (commit {1:N0}% of limit; {2:N1} of {3:N1} GB available)"
        if ($d.Pressure) { Say ($line -f 'UNDER PRESSURE', $d.CommitPct, $m.AvailGB, $m.TotalGB) Yellow } else { Say ($line -f 'OK', $d.CommitPct, $m.AvailGB, $m.TotalGB) Green }
    } else { Say '  RAM health: could not be read on this PC (see notes at the end).' Yellow }
    if ($d.Top) { Say ("  Biggest user: {0} - {1:N1} GB in {2}" -f $d.Top.App, ($d.Top.MB / 1024), (Format-Count $d.Top.Procs 'process' 'processes')) }
    if ($acts.Count -eq 0 -and $d.Fail.Count) { Say '  Top actions: none found, but some checks could not run (see notes at the end), so this is not a clean bill of health.' Yellow }
    elseif ($acts.Count -eq 0) { Say '  Top actions: none. This PC is already lean.' Green }
    else {
        Say '  Top actions:'; $n = 0
        foreach ($a in ($acts | Select-Object -First 3)) { $n++; Say "    $n. $($a.Title). $($a.Detail)" White }
        if ($acts.Count -gt 3) { Say ("    (+{0} more below)" -f ($acts.Count - 3)) DarkGray }
    }
    if ($script:Managed) { Say '  NOTE: managed PC (domain or device management): report-only, nothing will be changed.' Yellow }
    if ($script:UserMismatch) { Say '  NOTE: elevated as a different account than the signed-in user: per-user changes and app removal are blocked.' Yellow }

    Say "`n== MEMORY ==" Cyan
    if ($m) {
        Say ("  Installed {0:N1} GB usable | available {1:N1} GB ({2:N0}%) | reclaimable cache {3}" -f $m.TotalGB, $m.AvailGB, $d.AvailPct, $(if ($null -ne $m.StandbyGB) { '{0:N1} GB' -f $m.StandbyGB } else { 'n/a' }))
        Say ("  Commit {0:N1} / {1:N1} GB ({2:N0}%) | hard-fault reads {3} pages/s | {4} processes" -f $m.CommitGB, $m.CommitLimitGB, $d.CommitPct, $(if ($null -ne $m.PagesIn) { '{0:N0}' -f $m.PagesIn } else { 'n/a' }), $m.Procs)
        if (-not $d.Pressure) { Say "  Windows uses spare RAM as cache on purpose; a 'RAM cleaner' would not help and can slow you down." DarkGray }
    }

    Say "`n== DIAGNOSIS ==" Cyan
    foreach ($n in $d.Notes) { Say ("  " + $n.Text) $(if ($n.Tone -eq 'warn') { 'Yellow' } else { 'Gray' }) }
    if ($d.Baseline -and $m) {
        $b = $d.Baseline
        Say ("  Since your last -Apply ({0}): commit {1:N1} -> {2:N1} GB | processes {3} -> {4} | startup items on {5} -> {6}. Compare after a reboot; single readings are noisy." -f $b.Time, $b.CommitGB, $m.CommitGB, $b.Procs, $m.Procs, $b.StartupOn, @($d.Items | Where-Object Enabled).Count) DarkGray
    }

    Say "`n== TOP RAM USERS (grouped by app) ==" Cyan
    $d.Groups | Select-Object -First 8 | ForEach-Object { Say ("  {0,-30} {1,3} procs  {2,6} MB" -f $(if ($_.App.Length -gt 30) { $_.App.Substring(0, 29) + '~' } else { $_.App }), $_.Procs, $_.MB) }

    Say "`n== STARTUP ITEMS ==" Cyan
    foreach ($i in $d.Items | Sort-Object Enabled -Descending) {
        $tag = if (-not $i.Enabled) { 'disabled   ' } elseif ($i.Risk) { "can defer ($($i.Risk))" } else { 'keep/review ' }
        Say ("  {0,-22} {1,-48} ~{2} MB now" -f $tag, $i.Display.Substring(0, [Math]::Min(48, $i.Display.Length)), $i.MemMB) $(if ($i.Risk -and $i.Enabled) { 'White' } else { 'DarkGray' })
    }

    Say "`n== PREINSTALLED APPS YOU PROBABLY DON'T USE ==" Cyan
    if ($d.Bloat.Count) { Say ('  ' + (($d.Bloat | ForEach-Object { $_.Name -replace '^(Microsoft\.|MicrosoftCorporationII\.)', '' }) -join ', ')); Say '  Remove from the menu (option 4). Per user, reinstallable from the Microsoft Store.' DarkGray }
    else { Say '  None of the known ones are installed for your account.' Green }

    Say "`n== CHANGES -Apply WOULD MAKE ==" Cyan
    if ($pend.Count -eq 0 -and $d.Fail.Count) { Say '  Could not check every tweak (see notes at the end).' Yellow }
    elseif ($pend.Count -eq 0) { Say '  None. This PC already has every tweak in the catalog.' Green }
    foreach ($t in $pend) {
        $why = Get-Block $t
        Say ("  [{0}] {1,-22} {2}{3}" -f $t.Risk, $t.Id, $t.Desc, $(if ($why) { " [blocked: $why]" } else { '' }))
        Say ("        you lose: " + (Get-Loses $t)) DarkGray
    }
    Say ("  ({0} of {1} catalog tweaks already applied or not applicable here)" -f ($cat.Count - $pend.Count), $cat.Count) DarkGray

    Say "`n== SECURITY CHECKS (read-only) ==" Cyan
    foreach ($h in $d.Checks) {
        $col = if ($null -eq $h.Ok) { 'DarkGray' } elseif ($h.Ok) { 'Green' } else { 'Yellow' }
        $mark = if ($null -eq $h.Ok) { '?' } elseif ($h.Ok) { 'OK' } else { '!!' }
        Say ("  [{0,2}] {1,-38} {2}" -f $mark, $h.Name, $h.Detail) $col
    }
    if ($d.Fail.Count) { Say "`n  Some parts could not be read on this PC (the rest is still valid):" Yellow; foreach ($f in $d.Fail) { Say "    - $f" DarkGray } }
    if (-not $script:IsAdmin) { Say "`n  Not running as admin: some checks and system-wide tweaks are limited. Use RamAltman.cmd." DarkGray }
    Say "`nNothing was changed by this report." White
}

# ---------- apply ----------
function Invoke-Apply {
    $all = @(Get-Catalog)
    $Only = @($Only -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })   # -File passes 'a,b' as one string
    if ($Only) {
        foreach ($o in $Only) { if ($all.Id -notcontains $o) { Say "Unknown id '$o' (ids are shown by -Scan)." Yellow } }
        $all = @($all | Where-Object { $Only -contains $_.Id })
    }
    $pend = @($all | Where-Object { try { Test-Pending $_ } catch { $false } })
    foreach ($g in ($pend | Where-Object { Get-Block $_ } | Group-Object { Get-Block $_ })) { Say "Skipping $(Format-Count $g.Count 'change'): $($g.Name)." Yellow }
    $pend = @($pend | Where-Object { -not (Get-Block $_) })
    if ($Yes -and -not $Only) {
        $med = @($pend | Where-Object { $_.Risk -ne 'Low' })
        if ($med.Count) { Say "-Yes applies Low-risk only; skipped $($med.Count) Medium (name them with -Only to include)." Yellow; $pend = @($pend | Where-Object { $_.Risk -eq 'Low' }) }
    }
    if ($pend.Count -eq 0) { Say 'Nothing to change.' Green; return }

    Say "`nPlanned changes:" Cyan
    foreach ($t in $pend) { Say ("  [{0}] {1,-10} {2,-22} {3}" -f $t.Risk, $t.Cat, $t.Id, $t.Desc); Say ("        you lose: " + (Get-Loses $t)) DarkGray }

    $run = @()
    foreach ($g in ($pend | Group-Object Cat)) {
        $low = @($g.Group | Where-Object { $_.Risk -eq 'Low' }); $med = @($g.Group | Where-Object { $_.Risk -ne 'Low' })
        if ($low.Count -and (Ask "`nApply $(Format-Count $low.Count 'Low-risk change') in '$($g.Name)'?")) { $run += $low }
        foreach ($t in $med) { if (Ask "`nMedium risk: $($t.Desc)`nApply?") { $run += $t } }
    }
    $res = @(Invoke-ApplySet $run)
    $ok = @($res | Where-Object { -not $_.Error }).Count; $bad = $res.Count - $ok
    Say "`nApplied $ok, failed $bad." White
    if ($ok) { Say "Undo anytime: RamAltman.ps1 -Undo (log: $script:LogPath). Reboot, then run -Scan to see the effect (service/startup changes apply from next boot)." White }
}

# Prompt-free core shared by the console and the window: gates re-checked, restore point, baseline, record-then-write.
function Invoke-ApplySet($tweaks) {
    $res = @(); $run = @()
    foreach ($t in @($tweaks | Where-Object { $_ })) { $why = Get-Block $t; if ($why) { $res += [pscustomobject]@{ Id = $t.Id; Error = "blocked: $why" } } else { $run += $t } }
    if ($run.Count -eq 0) { return $res }
    if ($script:IsAdmin) {
        try {
            # Compare sequence numbers: a RamAltman point from an earlier day must not count as new (Windows throttles to 1 per 24h).
            $seq0 = [int](Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Measure-Object SequenceNumber -Maximum).Maximum
            Checkpoint-Computer -Description 'RamAltman' -RestorePointType MODIFY_SETTINGS -WarningAction SilentlyContinue
            $seq1 = [int](Get-ComputerRestorePoint | Measure-Object SequenceNumber -Maximum).Maximum
            if ($seq1 -gt $seq0) { Say "Restore point created (#$seq1)." Green } else { throw 'Windows did not create a new one' }
        } catch { Say "No restore point (System Restore off, or Windows allows one per 24h): $($_.Exception.Message). The undo log still covers every change." Yellow }
    }

    if ($script:Log.Entries.Count -eq 0) {
        $m = Get-MemInfo
        $script:Log.Baseline = @{ Time = (Get-Date).ToString('s'); CommitGB = [math]::Round($m.CommitGB, 2); Procs = $m.Procs; StartupOn = @(Get-StartupItems | Where-Object Enabled).Count }
    }
    foreach ($t in $run) {
        $pending = $true; try { $pending = Test-Pending $t } catch { }
        if (-not $pending) { Say "  already done  $($t.Id)" DarkGray; $res += [pscustomobject]@{ Id = $t.Id; Error = $null }; continue }
        $err = Invoke-Tweak $t
        if ($err) { Say "  FAILED  $($t.Id): $err (rolled back)" Red } else { Say "  done    $($t.Id)" Green }
        $res += [pscustomobject]@{ Id = $t.Id; Error = $err }
    }
    $res
}

# ---------- menu, picker, debloat, saved report ----------
function Save-Report([switch]$WithLog, [switch]$Quiet) {
    # Local folder, not Desktop: Desktop is often OneDrive-synced and protected by Controlled Folder Access.
    $dir = Join-Path $script:Dir 'reports'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $f = Join-Path $dir ("RamAltman-{0}-{1}.txt" -f $(if ($WithLog) { 'support' } else { 'report' }), (Get-Date -Format 'yyyyMMdd-HHmm'))
    $txt = (Invoke-Scan 6>&1 | Out-String)
    if ($WithLog) { $txt += "`r`n== UNDO LOG ==`r`n" + $(if (Test-Path -LiteralPath $script:LogPath) { Get-Content -LiteralPath $script:LogPath -Raw } else { '(no changes made yet)' }) }
    Set-Content -LiteralPath $f -Value $txt -Encoding UTF8
    if ($Quiet) { return $f }
    Write-Host $txt
    Say "Saved on this PC only (nothing is uploaded): $f" Green
}

function Invoke-Pick {
    $pend = @(Get-Catalog | Where-Object { (Test-Pending $_) -and -not (Get-Block $_) })
    if ($pend.Count -eq 0) { Say 'Nothing to change.' Green; return }
    for ($i = 0; $i -lt $pend.Count; $i++) { Say ("  {0,2}  [{1}] {2}" -f ($i + 1), $pend[$i].Risk, $pend[$i].Desc); Say ("        you lose: " + (Get-Loses $pend[$i])) DarkGray }
    $idx = Read-Numbers 'Numbers to apply (e.g. 1,3,5), a = all incl. Medium risk, blank = cancel' $pend.Count
    if ($idx.Count -eq 0) { return }
    $script:Only = @($idx | ForEach-Object { $pend[$_].Id }); $script:Yes = $true   # picking by number is the consent
    try { Invoke-Apply } finally { $script:Only = $null; $script:Yes = $false }
}

function Invoke-Debloat {
    if ($script:Managed -or $script:UserMismatch) { Say 'App removal is blocked on managed PCs and when elevated as a different account.' Yellow; return }
    $apps = @(Get-BloatApps)
    if ($apps.Count -eq 0) { Say 'None of the known preinstalled apps are installed for your account.' Green; return }
    for ($i = 0; $i -lt $apps.Count; $i++) { Say ("  {0,2}  {1}" -f ($i + 1), $apps[$i].Name) }
    $idx = Read-Numbers 'Numbers to remove (e.g. 1,3), a = all, blank = cancel' $apps.Count
    if ($idx.Count -eq 0) { return }
    if (-not (Ask "Remove $(Format-Count $idx.Count 'app') for your account? This is NOT covered by -Undo (reinstall from the Microsoft Store)")) { return }
    foreach ($r in (Remove-BloatApps @($idx | ForEach-Object { $apps[$_].Name }))) { if ($r.Ok) { Say "  removed  $($r.Name)" Green } else { Say "  FAILED   $($r.Name): $($r.Error)" Red } }
}

# Per-user removal of listed preinstalled apps only. Not covered by Undo (reinstall from the Microsoft Store).
function Remove-BloatApps($names) {
    foreach ($n in @($names)) {
        if ($script:Bloat -notcontains $n) { [pscustomobject]@{ Name = $n; Ok = $false; Error = 'not on the preinstalled-apps list' }; continue }
        try { Get-AppxPackage -Name $n | Remove-AppxPackage -ErrorAction Stop; [pscustomobject]@{ Name = $n; Ok = $true; Error = $null } }
        catch { [pscustomobject]@{ Name = $n; Ok = $false; Error = $_.Exception.Message } }
    }
}

function Invoke-Menu {
    $bad = 0
    while ($true) {
        Say "`n=== RamAltman v$script:Version ===  (admin: $script:IsAdmin)" Cyan
        Say '  1  Report: memory, what is using it, what can be trimmed'
        Say '  2  Apply recommended changes (asks per category)'
        Say '  3  Choose changes one by one'
        Say '  4  Remove preinstalled apps'
        Say '  5  Undo everything RamAltman changed'
        Say '  6  Save the report (stays on this PC)'
        Say '  7  Save a support bundle: report + undo log (stays on this PC)'
        Say '  Q  Quit'
        try {
            $c = Read-Host 'Choose'
            if ($null -eq $c) { return }
            switch ($c.Trim().ToLower()) {
                '1' { Invoke-Scan }
                '2' { $script:Yes = $false; $script:Only = $null; Invoke-Apply }
                '3' { Invoke-Pick }
                '4' { Invoke-Debloat }
                '5' { [void](Invoke-UndoAll) }
                '6' { Save-Report }
                '7' { Save-Report -WithLog }
                'q' { return }
            }
            $bad = 0
        } catch { Say "That action failed: $($_.Exception.Message)" Red; $bad++; if ($bad -ge 3) { return } }
    }
}

# ---------- selftest ----------
function Invoke-Selftest {
    $base = 'HKCU:\Software\RamAltmanTest'; $script:fails = 0
    function Check($ok, $msg) { if ($ok) { Say "  PASS  $msg" Green } else { Say "  FAIL  $msg" Red; $script:fails++ } }
    $script:LogPath = Join-Path $env:TEMP "ramaltman-selftest-$PID.json"
    if (Test-Path $base) { Remove-Item $base -Recurse -Force }
    $orig = [byte[]](2, 0, 0, 0, 9, 8, 7, 6, 5, 4, 3, 2)
    New-Item "$base\K2" -Force | Out-Null; New-ItemProperty "$base\K2" -Name V -Value 5 -PropertyType DWord | Out-Null
    New-Item "$base\K3" -Force | Out-Null; New-ItemProperty "$base\K3" -Name V -Value $orig -PropertyType Binary | Out-Null
    $t1 = New-Reg 't1' 'T' 'Low' 'value+key absent' "$base\K1" 'V' 1
    $t2 = New-Reg 't2' 'T' 'Low' 'value existed' "$base\K2" 'V' 0
    $t3 = New-Reg 't3' 'T' 'Low' 'binary startup flag' "$base\K3" 'V' ([byte[]](3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) 'Binary' 'StartupOff'
    $t4 = New-Reg 't4' 'T' 'Low' 'already applied' "$base\K2" 'W' 7; New-ItemProperty "$base\K2" -Name W -Value 7 -PropertyType DWord | Out-Null

    Say "`nSelftest 1: apply -> undo round trip (fresh log load, as a real -Undo would)" Cyan
    Load-Log
    Check (Test-Pending $t1) 'pending detected before apply'
    Check (-not (Test-Pending $t4)) 'already-applied tweak is not pending'
    foreach ($t in $t1, $t2, $t3) { Check ($null -eq (Invoke-Tweak $t)) "applied $($t.Id)"; Check (-not (Test-Pending $t)) "$($t.Id) now in effect" }
    Check ((Get-RegVal "$base\K2" 'V') -eq 0) 'K2 changed to 0'
    Load-Log
    Check ($script:Log.Entries.Count -eq 3) 'log persisted 3 entries'
    [void](Invoke-UndoAll 6>$null)
    Check (-not (Test-Path "$base\K1")) 'K1: key we created is removed again'
    Check ((Get-RegVal "$base\K2" 'V') -eq 5 -and (Get-RegKind "$base\K2" 'V') -eq 'DWord') 'K2: value restored to 5 (DWord)'
    Check (Test-Same (Get-RegVal "$base\K3" 'V') $orig) 'K3: binary restored byte-for-byte'
    Check ((Get-RegVal "$base\K2" 'W') -eq 7) 'untouched value W unchanged'

    Say "`nSelftest 2: a failing write rolls back and is not logged" Cyan
    Load-Log
    $bad = New-Reg 'bad' 'T' 'Low' 'invalid path' 'HKCU:\Software\RamAltmanTest\K9' 'V' 'notanint' 'DWord'
    $r = Invoke-Tweak $bad
    Check ($null -ne $r) 'failure reported'
    Check ($script:Log.Entries.Count -eq 0) 'nothing logged for failed tweak'

    Say "`nSelftest 3: -Scan writes nothing" Cyan
    Remove-Item -LiteralPath $script:LogPath -ErrorAction SilentlyContinue
    $snap = { (Get-Catalog | ForEach-Object { $t = $_; $s = switch ($t.Kind) { 'Reg' { (Get-RegVal $t.Path $t.Name) -join ',' } 'Svc' { "$((Get-Service $t.Name -ErrorAction SilentlyContinue).StartType)" } 'Task' { "$((Get-ScheduledTask -TaskPath $t.TaskPath -TaskName $t.Name -ErrorAction SilentlyContinue).State)" } }; "$($t.Id)=$s" }) -join '|' }
    $before = & $snap
    Load-Log; Invoke-Scan 6>$null
    Check ((& $snap) -eq $before) 'catalog state identical before/after scan'
    Check (-not (Test-Path $script:LogPath)) 'scan created no undo log'

    # The fast COM task read must see a change made by the cmdlets at once, or every task tweak would "fail" and roll back.
    Say "`nSelftest 3b: task state read (COM) follows Disable/Enable immediately" Cyan
    $probe = 'RamAltmanSelftestProbe'
    try {
        Register-ScheduledTask -TaskName $probe -TaskPath '\' -Action (New-ScheduledTaskAction -Execute 'cmd.exe' -Argument '/c exit') -Trigger (New-ScheduledTaskTrigger -Once -At ((Get-Date).AddYears(1))) -ErrorAction Stop | Out-Null
        Check (Test-TaskEnabled '\' $probe) 'new task reads enabled'
        Disable-ScheduledTask -TaskPath '\' -TaskName $probe | Out-Null
        Check (-not (Test-TaskEnabled '\' $probe)) 'reads disabled right after Disable-ScheduledTask'
        Enable-ScheduledTask -TaskPath '\' -TaskName $probe | Out-Null
        Check (Test-TaskEnabled '\' $probe) 'reads enabled right after Enable-ScheduledTask'
        Check (-not (Test-TaskEnabled '\' 'RamAltmanNoSuchTask')) 'a missing task reads as nothing to do'
    } catch { Say "  SKIP  could not create a scratch task for this user: $($_.Exception.Message)" Yellow }
    finally { Unregister-ScheduledTask -TaskName $probe -TaskPath '\' -Confirm:$false -ErrorAction SilentlyContinue }

    if ($script:IsAdmin) {
        Say "`nSelftest 4: admin paths on scratch objects (service, scheduled task, HKLM key)" Cyan
        $svc = 'RamAltmanTestSvc'
        try {
            New-Service -Name $svc -BinaryPathName "$env:windir\System32\RamAltmanTest.exe" -StartupType Automatic | Out-Null
            $ts = New-Svc 'tsvc' 'scratch service' $svc
            Load-Log
            Check (Test-Pending $ts) 'scratch service starts Automatic'
            Check ($null -eq (Invoke-Tweak $ts)) 'tweak applied to service'
            Check ("$((Get-Service $svc).StartType)" -eq 'Manual') 'service is Manual'
            [void](Invoke-UndoAll 6>$null)
            Check ("$((Get-Service $svc).StartType)" -eq 'Automatic') 'undo restores Automatic'
            & sc.exe config $svc start= delayed-auto | Out-Null
            Load-Log
            Check ($null -eq (Invoke-Tweak $ts)) 'tweak applied to delayed-auto service'
            [void](Invoke-UndoAll 6>$null)
            Check ((Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Services\$svc" 'Start') -eq 2 -and (Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Services\$svc" 'DelayedAutostart') -eq 1) 'undo restores delayed-auto'
        } catch { Check $false "service test crashed: $($_.Exception.Message)" }
        finally { & sc.exe delete $svc | Out-Null }
        $tp = '\RamAltmanTest\'
        try {
            Register-ScheduledTask -TaskName 'Probe' -TaskPath $tp -Action (New-ScheduledTaskAction -Execute 'cmd.exe' -Argument '/c exit') -Trigger (New-ScheduledTaskTrigger -Once -At ((Get-Date).AddYears(1))) | Out-Null
            $tt = New-Task 'ttask' 'scratch task' $tp 'Probe'
            Load-Log
            Check (Test-Pending $tt) 'scratch task is enabled'
            Check ($null -eq (Invoke-Tweak $tt)) 'tweak applied to task'
            Check ("$((Get-ScheduledTask -TaskPath $tp -TaskName 'Probe').State)" -eq 'Disabled') 'task is Disabled'
            [void](Invoke-UndoAll 6>$null)
            Check ("$((Get-ScheduledTask -TaskPath $tp -TaskName 'Probe').State)" -ne 'Disabled') 'undo re-enables task'
        } catch { Check $false "task test crashed: $($_.Exception.Message)" }
        finally { Unregister-ScheduledTask -TaskName 'Probe' -TaskPath $tp -Confirm:$false -ErrorAction SilentlyContinue }
        try {
            $hb = 'HKLM:\SOFTWARE\RamAltmanTest'; Remove-Item $hb -Recurse -Force -ErrorAction SilentlyContinue
            $th = New-Reg 'thklm' 'T' 'Low' 'HKLM scratch' "$hb\K" 'V' 1
            Load-Log
            Check ($null -eq (Invoke-Tweak $th)) 'HKLM value written'
            [void](Invoke-UndoAll 6>$null)
            Check (-not (Test-Path "$hb\K")) 'HKLM key we created is removed again'
        } catch { Check $false "HKLM test crashed: $($_.Exception.Message)" }
        finally { Remove-Item 'HKLM:\SOFTWARE\RamAltmanTest' -Recurse -Force -ErrorAction SilentlyContinue }
    } else { Say "`nSelftest 4 skipped: needs admin (run RamAltman.cmd -Selftest) to test service, task and HKLM paths on scratch objects." Yellow }

    Remove-Item $base -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem $env:TEMP -Filter "ramaltman-selftest-$PID*" -ErrorAction SilentlyContinue | Remove-Item -Force
    if ($script:fails) { Say "`n$(Format-Count $script:fails 'check') FAILED" Red } else { Say "`nAll checks passed." Green }
    exit $script:fails
}

# ---------- window (WPF). Same family as Diskman; RamAltman's own violet accent. ----------
$script:Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="RamAltman - memory check-up" Height="760" Width="1100" MinHeight="640" MinWidth="920"
        WindowStartupLocation="CenterScreen" Background="#141416" Foreground="#EDEDED" FontFamily="Segoe UI" FontSize="13"
        UseLayoutRounding="True" SnapsToDevicePixels="True" TextOptions.TextFormattingMode="Ideal">
    <Window.TaskbarItemInfo><TaskbarItemInfo x:Name="Taskbar"/></Window.TaskbarItemInfo>
    <Window.Resources>
        <SolidColorBrush x:Key="Ground" Color="#141416"/>
        <SolidColorBrush x:Key="Card" Color="#1E1E22"/>
        <SolidColorBrush x:Key="Panel" Color="#1C1C20"/>
        <SolidColorBrush x:Key="Surface" Color="#16161A"/>
        <SolidColorBrush x:Key="InputBg" Color="#202026"/>
        <SolidColorBrush x:Key="Border" Color="#333338"/>
        <SolidColorBrush x:Key="BorderMid" Color="#3F3F46"/>
        <SolidColorBrush x:Key="Text" Color="#EDEDED"/>
        <SolidColorBrush x:Key="TextBody" Color="#D4D4D8"/>
        <SolidColorBrush x:Key="TextDim" Color="#A1A1AA"/>
        <SolidColorBrush x:Key="Accent" Color="#8B7CF6"/>
        <SolidColorBrush x:Key="AccentFill" Color="#5B4BD6"/>
        <SolidColorBrush x:Key="Good" Color="#2EC4B6"/>
        <SolidColorBrush x:Key="Warn" Color="#FFB703"/>
        <SolidColorBrush x:Key="Bad" Color="#E63946"/>
        <SolidColorBrush x:Key="ConsoleBg" Color="#0D0D0F"/>

        <Style x:Key="FocusRing">
            <Setter Property="Control.Template">
                <Setter.Value>
                    <ControlTemplate><Rectangle Margin="-2" Stroke="#B9AEFF" StrokeThickness="2" RadiusX="6" RadiusY="6"/></ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ScrollThumb" TargetType="Thumb">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Thumb">
                        <Border x:Name="b" Background="#4A4A52" CornerRadius="4" Margin="2"/>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#6B6B75"/></Trigger>
                            <Trigger Property="IsDragging" Value="True"><Setter TargetName="b" Property="Background" Value="#8B7CF6"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="ScrollPage" TargetType="RepeatButton">
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style TargetType="ScrollBar">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Width" Value="12"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Track x:Name="PART_Track" IsDirectionReversed="True">
                            <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                            <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}"/></Track.Thumb>
                            <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
                        </Track>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="Height" Value="12"/>
                    <Setter Property="Template">
                        <Setter.Value>
                            <ControlTemplate TargetType="ScrollBar">
                                <Track x:Name="PART_Track">
                                    <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                                    <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}"/></Track.Thumb>
                                    <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
                                </Track>
                            </ControlTemplate>
                        </Setter.Value>
                    </Setter>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="Button">
            <Setter Property="Background" Value="#2A2A30"/>
            <Setter Property="Foreground" Value="{StaticResource Text}"/>
            <Setter Property="BorderBrush" Value="{StaticResource BorderMid}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,7"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="5" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#383842"/><Setter TargetName="b" Property="BorderBrush" Value="#8B7CF6"/></Trigger>
                            <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#1C1C20"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
            <Setter Property="Background" Value="#5B4BD6"/>
            <Setter Property="BorderBrush" Value="#8B7CF6"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="Padding" Value="18,9"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="5" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#6D5DE8"/><Setter TargetName="b" Property="BorderBrush" Value="#B9AEFF"/></Trigger>
                            <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#4536B0"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
            <Setter Property="Background" Value="#9D0208"/>
            <Setter Property="BorderBrush" Value="#E63946"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="5" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#C1121F"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="Link" TargetType="Button">
            <Setter Property="Foreground" Value="{StaticResource Accent}"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="8,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="b" Background="Transparent" CornerRadius="4" Padding="{TemplateBinding Padding}"><ContentPresenter VerticalAlignment="Center"/></Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#25252C"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="CheckBox">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <Border x:Name="box" Width="18" Height="18" CornerRadius="4" Background="#202026" BorderBrush="#5A5A64" BorderThickness="1.5">
                            <Path x:Name="tick" Data="M3.5,9 L7.5,13 L14.5,5" Stroke="#FFFFFF" StrokeThickness="2" Visibility="Collapsed"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True"><Setter TargetName="box" Property="Background" Value="#5B4BD6"/><Setter TargetName="box" Property="BorderBrush" Value="#8B7CF6"/><Setter TargetName="tick" Property="Visibility" Value="Visible"/></Trigger>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#B9AEFF"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="box" Property="Opacity" Value="0.3"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ProgressBar">
            <Setter Property="Background" Value="#26262C"/>
            <Setter Property="Foreground" Value="{StaticResource Accent}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ProgressBar">
                        <Border Background="{TemplateBinding Background}" CornerRadius="4">
                            <Grid x:Name="PART_Track"><Rectangle x:Name="PART_Indicator" Fill="{TemplateBinding Foreground}" HorizontalAlignment="Left" RadiusX="4" RadiusY="4"/></Grid>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="TabItem">
            <Setter Property="Foreground" Value="{StaticResource TextDim}"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="16,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TabItem">
                        <Border x:Name="b" Background="#1C1C20" BorderBrush="#333338" BorderThickness="1,1,1,0" CornerRadius="6,6,0,0" Padding="{TemplateBinding Padding}" Margin="0,0,4,0">
                            <ContentPresenter ContentSource="Header"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#28282E"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
                            <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#16161A"/><Setter TargetName="b" Property="BorderBrush" Value="#8B7CF6"/><Setter Property="Foreground" Value="#8B7CF6"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="DataGrid">
            <Setter Property="Background" Value="{StaticResource Surface}"/>
            <Setter Property="Foreground" Value="{StaticResource Text}"/>
            <Setter Property="BorderBrush" Value="{StaticResource Border}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="RowBackground" Value="{StaticResource Surface}"/>
            <Setter Property="AlternatingRowBackground" Value="#1A1A1E"/>
            <Setter Property="GridLinesVisibility" Value="Horizontal"/>
            <Setter Property="HorizontalGridLinesBrush" Value="#26262B"/>
            <Setter Property="HeadersVisibility" Value="Column"/>
            <Setter Property="CanUserAddRows" Value="False"/>
            <Setter Property="CanUserDeleteRows" Value="False"/>
            <Setter Property="CanUserResizeRows" Value="False"/>
            <Setter Property="AutoGenerateColumns" Value="False"/>
            <Setter Property="SelectionMode" Value="Single"/>
            <Setter Property="MinRowHeight" Value="34"/>
            <Setter Property="FontSize" Value="12"/>
        </Style>
        <Style TargetType="DataGridColumnHeader">
            <Setter Property="Background" Value="{StaticResource InputBg}"/>
            <Setter Property="Foreground" Value="{StaticResource TextDim}"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="BorderBrush" Value="{StaticResource Border}"/>
            <Setter Property="BorderThickness" Value="0,0,1,1"/>
        </Style>
        <Style TargetType="DataGridCell">
            <Setter Property="Foreground" Value="{StaticResource Text}"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="DataGridCell">
                        <Border Background="Transparent" Padding="10,7"><ContentPresenter VerticalAlignment="Center"/></Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="DataGridRow">
            <Setter Property="BorderThickness" Value="0"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#24242B"/></Trigger>
                <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#2A2550"/></Trigger>
            </Style.Triggers>
        </Style>
        <Style x:Key="Wrap" TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style>
        <Style x:Key="WrapDim" TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="Foreground" Value="#A1A1AA"/></Style>
        <Style x:Key="Num" TargetType="TextBlock"><Setter Property="HorizontalAlignment" Value="Right"/><Setter Property="Typography.NumeralAlignment" Value="Tabular"/></Style>
        <Style x:Key="H2" TargetType="TextBlock"><Setter Property="FontSize" Value="14"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,0,8"/></Style>
        <Style x:Key="Icon" TargetType="TextBlock"><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="16"/></Style>
    </Window.Resources>

    <Grid Margin="16,14,16,10">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="68"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Brand and stepper -->
        <Grid Grid.Row="0" Margin="0,0,0,12">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock Text="RamAltman" FontSize="20" FontWeight="Bold" Foreground="{StaticResource Accent}"/>
                <TextBlock Text="  |  Memory check-up" FontSize="13" Foreground="{StaticResource TextDim}" VerticalAlignment="Center"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" AutomationProperties.Name="Steps">
                <Border x:Name="StepCheck" CornerRadius="14" BorderThickness="1" Padding="12,4" Margin="0,0,6,0"><TextBlock x:Name="StepCheckText" Text="1  Check" FontWeight="SemiBold" FontSize="12"/></Border>
                <TextBlock Style="{StaticResource Icon}" Text="&#xE76C;" FontSize="10" Foreground="#5A5A64" VerticalAlignment="Center" Margin="0,0,6,0"/>
                <Border x:Name="StepReview" CornerRadius="14" BorderThickness="1" Padding="12,4" Margin="0,0,6,0"><TextBlock x:Name="StepReviewText" Text="2  Review" FontWeight="SemiBold" FontSize="12"/></Border>
                <TextBlock Style="{StaticResource Icon}" Text="&#xE76C;" FontSize="10" Foreground="#5A5A64" VerticalAlignment="Center" Margin="0,0,6,0"/>
                <Border x:Name="StepDone" CornerRadius="14" BorderThickness="1" Padding="12,4"><TextBlock x:Name="StepDoneText" Text="3  Done" FontWeight="SemiBold" FontSize="12"/></Border>
            </StackPanel>
        </Grid>

        <!-- Live RAM strip -->
        <Border Grid.Row="1" Background="{StaticResource Panel}" BorderBrush="{StaticResource Border}" BorderThickness="1" CornerRadius="6" Padding="16,11">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="130"/><ColumnDefinition Width="130"/><ColumnDefinition Width="130"/><ColumnDefinition Width="*"/><ColumnDefinition Width="170"/>
                </Grid.ColumnDefinitions>
                <StackPanel><TextBlock Text="Usable RAM" Foreground="{StaticResource TextDim}" FontSize="11"/><TextBlock x:Name="TxtRamTotal" Text="--" FontSize="16" FontWeight="Bold" Margin="0,2,0,0"/></StackPanel>
                <StackPanel Grid.Column="1"><TextBlock Text="In use" Foreground="{StaticResource TextDim}" FontSize="11"/><TextBlock x:Name="TxtRamUsed" Text="--" FontSize="16" FontWeight="Bold" Margin="0,2,0,0"/></StackPanel>
                <StackPanel Grid.Column="2"><TextBlock Text="Available" Foreground="{StaticResource TextDim}" FontSize="11"/><TextBlock x:Name="TxtRamFree" Text="--" FontSize="16" FontWeight="Bold" Margin="0,2,0,0"/></StackPanel>
                <StackPanel Grid.Column="3" VerticalAlignment="Center" Margin="8,0,24,0">
                    <Grid Margin="0,0,0,5">
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <TextBlock x:Name="TxtCommit" Text="Committed memory" FontSize="11" Foreground="{StaticResource TextDim}" TextTrimming="CharacterEllipsis"
                                   ToolTip="Memory apps have reserved, out of RAM plus the page file. Above about 85% apps can fail to start."/>
                        <TextBlock x:Name="TxtCommitPct" Grid.Column="1" Text="--" FontSize="11" FontWeight="Bold" Foreground="{StaticResource Accent}"/>
                    </Grid>
                    <ProgressBar x:Name="BarCommit" Height="8" Maximum="100" Value="0" AutomationProperties.Name="Committed memory"/>
                </StackPanel>
                <StackPanel Grid.Column="4" HorizontalAlignment="Right" VerticalAlignment="Center">
                    <TextBlock Text="RAM health" Foreground="{StaticResource TextDim}" FontSize="11" HorizontalAlignment="Right"/>
                    <TextBlock x:Name="TxtHealth" Text="Checking" FontSize="17" FontWeight="Bold" Foreground="{StaticResource TextDim}" HorizontalAlignment="Right" Margin="0,2,0,0"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Gate banner: managed PC, different account, or not admin -->
        <Border x:Name="Banner" Grid.Row="2" Visibility="Collapsed" Margin="0,10,0,0" Background="#221E12" BorderBrush="#6B5418" BorderThickness="1" CornerRadius="6" Padding="14,8">
            <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <TextBlock Style="{StaticResource Icon}" Text="&#xE7BA;" Foreground="{StaticResource Warn}" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <TextBlock x:Name="TxtBanner" Grid.Column="1" TextWrapping="Wrap" Foreground="#F1E3BE" FontSize="12" VerticalAlignment="Center"/>
                <Button x:Name="BtnAdmin" Grid.Column="2" Content="Restart as administrator" Margin="12,0,0,0"/>
            </Grid>
        </Border>

        <!-- Pages -->
        <Grid Grid.Row="3" Margin="0,16,0,0">

            <!-- 1. CHECK -->
            <Grid x:Name="PageCheck">
                <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                <StackPanel Margin="0,0,0,18">
                    <TextBlock x:Name="TxtVerdict" Text="Checking your PC..." FontSize="24" FontWeight="SemiBold" TextWrapping="Wrap"/>
                    <TextBlock x:Name="TxtVerdictSub" Text="Reading memory, startup apps and Windows settings. Nothing is changed." FontSize="13" Foreground="{StaticResource TextDim}" TextWrapping="Wrap" Margin="0,5,0,0" MaxWidth="760" HorizontalAlignment="Left"/>
                    <Border x:Name="Scanning" Height="3" Width="240" HorizontalAlignment="Left" Margin="0,12,0,0" Background="#26262C" CornerRadius="2" ClipToBounds="True">
                        <Rectangle x:Name="ScanBar" Width="70" Fill="{StaticResource Accent}" RadiusX="2" RadiusY="2" HorizontalAlignment="Left">
                            <Rectangle.RenderTransform><TranslateTransform/></Rectangle.RenderTransform>
                        </Rectangle>
                    </Border>
                </StackPanel>
                <Grid Grid.Row="1">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="24"/><ColumnDefinition Width="380"/></Grid.ColumnDefinitions>
                    <Grid>
                        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                        <TextBlock Text="Apps using the most memory" Style="{StaticResource H2}"/>
                        <DataGrid x:Name="GridApps" Grid.Row="1" IsReadOnly="True" AutomationProperties.Name="Apps using the most memory">
                            <DataGrid.Columns>
                                <DataGridTextColumn Header="App" Binding="{Binding App}" Width="*" FontWeight="SemiBold"/>
                                <DataGridTextColumn Header="Processes" Binding="{Binding Procs}" Width="80" ElementStyle="{StaticResource Num}"/>
                                <DataGridTextColumn Header="Memory" Binding="{Binding Size}" SortMemberPath="MB" Width="90" ElementStyle="{StaticResource Num}"/>
                                <DataGridTextColumn Header="Share of RAM" Binding="{Binding Share}" SortMemberPath="MB" Width="100" ElementStyle="{StaticResource Num}"/>
                            </DataGrid.Columns>
                        </DataGrid>
                    </Grid>
                    <Grid Grid.Column="2">
                        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                        <TextBlock Text="What we found" Style="{StaticResource H2}"/>
                        <Border Grid.Row="1" Background="{StaticResource Card}" BorderBrush="{StaticResource Border}" BorderThickness="1" CornerRadius="6">
                            <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="0,4">
                                <StackPanel x:Name="ListFindings" Margin="14,8"/>
                            </ScrollViewer>
                        </Border>
                    </Grid>
                </Grid>
                <Grid Grid.Row="2" Margin="0,14,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <TextBlock x:Name="TxtCheckNote" Text="" Foreground="{StaticResource TextDim}" FontSize="12" VerticalAlignment="Center" TextWrapping="Wrap"/>
                    <Button x:Name="BtnAdvanced" Grid.Column="1" Style="{StaticResource Link}" Content="Advanced options" Margin="12,0,10,0"/>
                    <Button x:Name="BtnReview" Grid.Column="2" Style="{StaticResource Primary}" Content="Review changes" IsEnabled="False"/>
                </Grid>
            </Grid>

            <!-- 2. REVIEW -->
            <Grid x:Name="PageReview" Visibility="Collapsed">
                <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                <StackPanel Margin="0,0,0,14">
                    <TextBlock x:Name="TxtReviewTitle" Text="Review changes" FontSize="24" FontWeight="SemiBold"/>
                    <TextBlock Text="Ticked changes are the safe ones. Untick anything you want to keep. Every change here can be undone later." FontSize="13" Foreground="{StaticResource TextDim}" TextWrapping="Wrap" Margin="0,5,0,0"/>
                </StackPanel>
                <DataGrid x:Name="GridChanges" Grid.Row="1" AutomationProperties.Name="Proposed changes" CanUserSortColumns="False">
                    <DataGrid.RowStyle>
                        <Style TargetType="DataGridRow" BasedOn="{StaticResource {x:Type DataGridRow}}">
                            <Style.Triggers>
                                <DataTrigger Binding="{Binding CanSelect}" Value="False"><Setter Property="Opacity" Value="0.8"/></DataTrigger>
                            </Style.Triggers>
                        </Style>
                    </DataGrid.RowStyle>
                    <DataGrid.Columns>
                        <DataGridTemplateColumn Header="" Width="44">
                            <DataGridTemplateColumn.CellTemplate>
                                <DataTemplate>
                                    <CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" IsEnabled="{Binding CanSelect}" HorizontalAlignment="Center" AutomationProperties.Name="Apply this change"/>
                                </DataTemplate>
                            </DataGridTemplateColumn.CellTemplate>
                        </DataGridTemplateColumn>
                        <DataGridTextColumn Header="Change" Binding="{Binding Desc}" Width="2*" IsReadOnly="True" ElementStyle="{StaticResource Wrap}"/>
                        <DataGridTextColumn Header="What you lose" Binding="{Binding Loses}" Width="2*" IsReadOnly="True" ElementStyle="{StaticResource WrapDim}"/>
                        <DataGridTemplateColumn Header="Risk" Width="86">
                            <DataGridTemplateColumn.CellTemplate>
                                <DataTemplate>
                                    <Border x:Name="pill" CornerRadius="9" Padding="8,2" HorizontalAlignment="Left" BorderThickness="1" BorderBrush="#2EC4B6" Background="#12302D">
                                        <TextBlock x:Name="pillText" Text="{Binding RiskText}" FontSize="11" FontWeight="SemiBold" Foreground="#5EE0D3"/>
                                    </Border>
                                    <DataTemplate.Triggers>
                                        <DataTrigger Binding="{Binding Risk}" Value="Med">
                                            <Setter TargetName="pill" Property="BorderBrush" Value="#FFB703"/>
                                            <Setter TargetName="pill" Property="Background" Value="#33290E"/>
                                            <Setter TargetName="pillText" Property="Foreground" Value="#FFD166"/>
                                        </DataTrigger>
                                    </DataTemplate.Triggers>
                                </DataTemplate>
                            </DataGridTemplateColumn.CellTemplate>
                        </DataGridTemplateColumn>
                        <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="120" IsReadOnly="True" ElementStyle="{StaticResource WrapDim}"/>
                    </DataGrid.Columns>
                </DataGrid>
                <Grid Grid.Row="2" Margin="0,14,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <Button x:Name="BtnBack" Content="Back"/>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="16,0">
                        <TextBlock x:Name="TxtSelected" Text="" Foreground="{StaticResource TextDim}" FontSize="12" TextWrapping="Wrap"/>
                        <Border x:Name="ApplyBusy" Visibility="Collapsed" Height="3" Width="240" HorizontalAlignment="Left" Margin="0,8,0,0" Background="#26262C" CornerRadius="2" ClipToBounds="True">
                            <Rectangle x:Name="ApplyBar" Width="70" Fill="{StaticResource Accent}" RadiusX="2" RadiusY="2" HorizontalAlignment="Left">
                                <Rectangle.RenderTransform><TranslateTransform/></Rectangle.RenderTransform>
                            </Rectangle>
                        </Border>
                    </StackPanel>
                    <Button x:Name="BtnApply" Grid.Column="2" Style="{StaticResource Primary}" Content="Apply changes"/>
                </Grid>
            </Grid>

            <!-- 3. DONE -->
            <Grid x:Name="PageDone" Visibility="Collapsed">
                <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                <StackPanel Margin="0,0,0,14">
                    <TextBlock x:Name="TxtDoneTitle" Text="Done" FontSize="24" FontWeight="SemiBold"/>
                    <TextBlock x:Name="TxtDoneSub" FontSize="13" Foreground="{StaticResource TextDim}" TextWrapping="Wrap" Margin="0,5,0,0"
                               Text="Restart your PC to finish: startup and service changes apply from the next sign-in. You can undo everything at any time."/>
                </StackPanel>
                <DataGrid x:Name="GridResults" Grid.Row="1" IsReadOnly="True" AutomationProperties.Name="Results">
                    <DataGrid.Columns>
                        <DataGridTemplateColumn Header="Result" Width="110">
                            <DataGridTemplateColumn.CellTemplate>
                                <DataTemplate>
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock x:Name="ic" FontFamily="Segoe MDL2 Assets" Text="&#xE73E;" Foreground="#2EC4B6" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                        <TextBlock x:Name="lb" Text="{Binding Result}" Foreground="#5EE0D3" FontWeight="SemiBold"/>
                                    </StackPanel>
                                    <DataTemplate.Triggers>
                                        <DataTrigger Binding="{Binding State}" Value="skipped">
                                            <Setter TargetName="ic" Property="Text" Value="&#xE7BA;"/>
                                            <Setter TargetName="ic" Property="Foreground" Value="#FFB703"/>
                                            <Setter TargetName="lb" Property="Foreground" Value="#FFD166"/>
                                        </DataTrigger>
                                        <DataTrigger Binding="{Binding State}" Value="failed">
                                            <Setter TargetName="ic" Property="Text" Value="&#xE711;"/>
                                            <Setter TargetName="ic" Property="Foreground" Value="#E63946"/>
                                            <Setter TargetName="lb" Property="Foreground" Value="#FF8A93"/>
                                        </DataTrigger>
                                    </DataTemplate.Triggers>
                                </DataTemplate>
                            </DataGridTemplateColumn.CellTemplate>
                        </DataGridTemplateColumn>
                        <DataGridTextColumn Header="Change" Binding="{Binding Desc}" Width="2*" ElementStyle="{StaticResource Wrap}"/>
                        <DataGridTextColumn Header="Note" Binding="{Binding Note}" Width="*" ElementStyle="{StaticResource WrapDim}"/>
                    </DataGrid.Columns>
                </DataGrid>
                <Grid Grid.Row="2" Margin="0,14,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <Button x:Name="BtnUndoDone" Content="Undo all changes" ToolTip="Restores every change RamAltman has recorded, including earlier sessions"/>
                    <Button x:Name="BtnCheckAgain" Grid.Column="2" Style="{StaticResource Primary}" Content="Check again"/>
                </Grid>
            </Grid>

            <!-- ADVANCED -->
            <Grid x:Name="PageAdvanced" Visibility="Collapsed">
                <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                <Grid Margin="0,0,0,12">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <Button x:Name="BtnAdvBack" Style="{StaticResource Link}" Margin="-8,0,12,0">
                        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Icon}" Text="&#xE72B;" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Back to check-up"/></StackPanel>
                    </Button>
                    <TextBlock Grid.Column="1" Text="Advanced options" FontSize="20" FontWeight="SemiBold" VerticalAlignment="Center"/>
                </Grid>
                <TabControl x:Name="TabsAdvanced" Grid.Row="1" Background="{StaticResource Surface}" BorderBrush="{StaticResource Border}" Padding="12">
                    <TabItem Header="Startup apps">
                        <Grid>
                            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                            <TextBlock Text="Apps that start when you sign in. Only the ones marked 'Can wait' are offered in Review; the rest are left alone." Foreground="{StaticResource TextDim}" TextWrapping="Wrap" Margin="0,0,0,10"/>
                            <DataGrid x:Name="GridStartup" Grid.Row="1" IsReadOnly="True" AutomationProperties.Name="Startup apps">
                                <DataGrid.Columns>
                                    <DataGridTextColumn Header="App" Binding="{Binding Name}" Width="2*" FontWeight="SemiBold"/>
                                    <DataGridTextColumn Header="State" Binding="{Binding State}" Width="110"/>
                                    <DataGridTextColumn Header="Memory now" Binding="{Binding Mem}" SortMemberPath="MemMB" Width="110" ElementStyle="{StaticResource Num}"/>
                                    <DataGridTextColumn Header="RamAltman's advice" Binding="{Binding Advice}" Width="2*" ElementStyle="{StaticResource WrapDim}"/>
                                </DataGrid.Columns>
                            </DataGrid>
                        </Grid>
                    </TabItem>
                    <TabItem Header="Preinstalled apps">
                        <Grid>
                            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                            <TextBlock Text="Removed for your account only. Undo cannot bring these back; reinstall any of them from the Microsoft Store. Xbox and gaming apps are never listed." Foreground="{StaticResource TextDim}" TextWrapping="Wrap" Margin="0,0,0,10"/>
                            <Grid Grid.Row="1">
                                <DataGrid x:Name="GridBloat" AutomationProperties.Name="Preinstalled apps" CanUserSortColumns="False">
                                    <DataGrid.Columns>
                                        <DataGridTemplateColumn Header="" Width="44">
                                            <DataGridTemplateColumn.CellTemplate>
                                                <DataTemplate><CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" AutomationProperties.Name="Remove this app"/></DataTemplate>
                                            </DataGridTemplateColumn.CellTemplate>
                                        </DataGridTemplateColumn>
                                        <DataGridTextColumn Header="App" Binding="{Binding Friendly}" Width="*" IsReadOnly="True" FontWeight="SemiBold"/>
                                        <DataGridTextColumn Header="Package" Binding="{Binding Name}" Width="*" IsReadOnly="True" ElementStyle="{StaticResource WrapDim}"/>
                                    </DataGrid.Columns>
                                </DataGrid>
                                <TextBlock x:Name="TxtBloatEmpty" Text="None of the known preinstalled apps are installed for your account." Foreground="{StaticResource TextDim}" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
                            </Grid>
                            <Button x:Name="BtnRemoveApps" Grid.Row="2" Style="{StaticResource Danger}" Content="Remove ticked apps" HorizontalAlignment="Right" Margin="0,12,0,0"/>
                        </Grid>
                    </TabItem>
                    <TabItem Header="Security">
                        <Grid>
                            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                            <TextBlock Text="Read-only checks. RamAltman reports these and changes none of them." Foreground="{StaticResource TextDim}" Margin="0,0,0,10"/>
                            <DataGrid x:Name="GridSecurity" Grid.Row="1" IsReadOnly="True" AutomationProperties.Name="Security checks">
                                <DataGrid.Columns>
                                    <DataGridTemplateColumn Header="" Width="44">
                                        <DataGridTemplateColumn.CellTemplate>
                                            <DataTemplate>
                                                <TextBlock x:Name="ic" FontFamily="Segoe MDL2 Assets" Text="&#xE73E;" Foreground="#2EC4B6" HorizontalAlignment="Center"/>
                                                <DataTemplate.Triggers>
                                                    <DataTrigger Binding="{Binding Mark}" Value="warn"><Setter TargetName="ic" Property="Text" Value="&#xE7BA;"/><Setter TargetName="ic" Property="Foreground" Value="#FFB703"/></DataTrigger>
                                                    <DataTrigger Binding="{Binding Mark}" Value="unknown"><Setter TargetName="ic" Property="Text" Value="&#xE9CE;"/><Setter TargetName="ic" Property="Foreground" Value="#A1A1AA"/></DataTrigger>
                                                </DataTemplate.Triggers>
                                            </DataTemplate>
                                        </DataGridTemplateColumn.CellTemplate>
                                    </DataGridTemplateColumn>
                                    <DataGridTextColumn Header="Check" Binding="{Binding Name}" Width="*" FontWeight="SemiBold"/>
                                    <DataGridTextColumn Header="Result" Binding="{Binding Detail}" Width="*" ElementStyle="{StaticResource WrapDim}"/>
                                </DataGrid.Columns>
                            </DataGrid>
                        </Grid>
                    </TabItem>
                    <TabItem Header="Change history">
                        <Grid>
                            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                            <TextBlock Text="Every change RamAltman made, recorded before it was made. Undo restores each one exactly as it was." Foreground="{StaticResource TextDim}" TextWrapping="Wrap" Margin="0,0,0,10"/>
                            <Grid Grid.Row="1">
                                <DataGrid x:Name="GridHistory" IsReadOnly="True" AutomationProperties.Name="Change history">
                                    <DataGrid.Columns>
                                        <DataGridTextColumn Header="When" Binding="{Binding Time}" Width="160"/>
                                        <DataGridTextColumn Header="Change" Binding="{Binding Id}" Width="*" FontWeight="SemiBold"/>
                                        <DataGridTextColumn Header="Kind" Binding="{Binding Kind}" Width="100" ElementStyle="{StaticResource WrapDim}"/>
                                    </DataGrid.Columns>
                                </DataGrid>
                                <TextBlock x:Name="TxtHistoryEmpty" Text="No changes yet. Anything you apply will be listed here." Foreground="{StaticResource TextDim}" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
                            </Grid>
                            <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
                                <Button x:Name="BtnSaveReport" Content="Save report" Margin="0,0,8,0" ToolTip="Saved on this PC only"/>
                                <Button x:Name="BtnSaveSupport" Content="Save support bundle" Margin="0,0,8,0" ToolTip="Report plus this history, saved on this PC only"/>
                                <Button x:Name="BtnUndoAll" Content="Undo all changes"/>
                            </StackPanel>
                        </Grid>
                    </TabItem>
                </TabControl>
            </Grid>
        </Grid>

        <!-- Activity log -->
        <Border Grid.Row="4" Margin="0,12,0,0" Background="{StaticResource ConsoleBg}" BorderBrush="{StaticResource Border}" BorderThickness="1" CornerRadius="6" Padding="10,5,4,5">
            <TextBox x:Name="TxtLog" AutomationProperties.Name="Activity log" Background="Transparent" Foreground="#7FD8CF" FontFamily="Consolas" FontSize="11"
                     BorderThickness="0" Padding="0" IsReadOnly="True" VerticalScrollBarVisibility="Hidden" TextWrapping="Wrap"
                     TextBlock.LineHeight="15" TextBlock.LineStackingStrategy="BlockLineHeight"/>
        </Border>

        <!-- Status bar -->
        <Grid Grid.Row="5" Margin="2,8,2,0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <TextBlock x:Name="TxtStatus" Text="Ready" FontSize="11" Foreground="{StaticResource TextDim}" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="TxtMode" Grid.Column="1" FontSize="11" Foreground="{StaticResource TextDim}" Margin="16,0"/>
            <TextBlock x:Name="TxtVersion" Grid.Column="2" FontSize="11" Foreground="{StaticResource TextDim}"/>
        </Grid>
    </Grid>
</Window>
'@

# Every confirmation defaults to No, so pressing Enter never changes anything.
function Confirm-Action($Message, $Title = 'RamAltman') {
    [System.Windows.MessageBox]::Show($Message, $Title, 'YesNo', 'Question', 'No') -eq 'Yes'
}

function Format-GB($gb) { '{0:N1} GB' -f $gb }

function Invoke-Gui {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $reader = New-Object System.Xml.XmlNodeReader ([xml]$script:Xaml)
    $w = [System.Windows.Markup.XamlReader]::Load($reader)
    $script:Ui = @{ Window = $w }
    $names = 'StepCheck', 'StepCheckText', 'StepReview', 'StepReviewText', 'StepDone', 'StepDoneText', 'TxtRamTotal', 'TxtRamUsed', 'TxtRamFree', 'TxtCommit', 'TxtCommitPct', 'BarCommit', 'TxtHealth',
        'Banner', 'TxtBanner', 'BtnAdmin', 'PageCheck', 'PageReview', 'PageDone', 'PageAdvanced', 'TxtVerdict', 'TxtVerdictSub', 'Scanning', 'ScanBar', 'GridApps', 'ListFindings', 'TxtCheckNote', 'BtnAdvanced', 'BtnReview',
        'TxtReviewTitle', 'GridChanges', 'BtnBack', 'TxtSelected', 'ApplyBusy', 'ApplyBar', 'BtnApply', 'TxtDoneTitle', 'TxtDoneSub', 'GridResults', 'BtnUndoDone', 'BtnCheckAgain', 'BtnAdvBack', 'TabsAdvanced', 'GridStartup', 'GridBloat',
        'TxtBloatEmpty', 'BtnRemoveApps', 'GridSecurity', 'GridHistory', 'TxtHistoryEmpty', 'BtnSaveReport', 'BtnSaveSupport', 'BtnUndoAll', 'TxtLog', 'TxtStatus', 'TxtMode', 'TxtVersion'
    foreach ($n in $names) { $c = $w.FindName($n); if (-not $c) { throw "UI control '$n' is missing from the XAML" }; $script:Ui[$n] = $c }
    $script:Ui.Taskbar = $w.TaskbarItemInfo
    # Fit small screens (1366x768, or 1080p at 150%): never open taller or wider than the work area.
    $wa = [System.Windows.SystemParameters]::WorkArea
    if ($wa.Height -lt $w.MinHeight) { $w.MinHeight = [Math]::Max(480, $wa.Height) }
    if ($wa.Width -lt $w.MinWidth) { $w.MinWidth = [Math]::Max(760, $wa.Width) }
    $w.Height = [Math]::Min($w.Height, $wa.Height); $w.Width = [Math]::Min($w.Width, $wa.Width)
    $script:App = @{ Data = $null; Job = $null; Rows = @(); BloatRows = @(); Step = 'Check' }
    $script:BrushConv = New-Object System.Windows.Media.BrushConverter
    $script:LogSink = { param($m, $c) Write-GuiLog ($m.Trim()) }

    $u = $script:Ui
    $u.TxtVersion.Text = "v$script:Version"
    $u.TxtMode.Text = if ($script:IsAdmin) { 'Administrator' } else { 'Standard user' }
    Update-Banner
    Set-Step 'Check' -NoAnim

    # Errors inside a click handler must never kill the window.
    $w.Dispatcher.add_UnhandledException({ param($s, $e) Write-GuiLog "Error: $($e.Exception.Message)"; $e.Handled = $true })

    # With nothing to review the primary becomes 'Check again', so the main button is never a dead end.
    $u.BtnReview.add_Click({ if (@($script:App.Rows | Where-Object CanSelect).Count) { Set-Step 'Review' } else { Start-GuiScan } })
    $u.BtnBack.add_Click({ Set-Step 'Check' })
    $u.BtnAdvanced.add_Click({ Show-History; Set-Step 'Advanced' })
    $u.BtnAdvBack.add_Click({ Set-Step 'Check' })
    $u.BtnApply.add_Click({ Invoke-GuiApply })
    $u.BtnCheckAgain.add_Click({ Start-GuiScan; Set-Step 'Check' })
    $u.BtnUndoDone.add_Click({ Invoke-GuiUndo })
    $u.BtnUndoAll.add_Click({ Invoke-GuiUndo })
    $u.BtnAdmin.add_Click({ Restart-GuiAsAdmin })
    $u.BtnRemoveApps.add_Click({ Invoke-GuiRemoveApps })
    $u.BtnSaveReport.add_Click({ Save-GuiReport })
    $u.BtnSaveSupport.add_Click({ Save-GuiReport -WithLog })
    # Checkbox clicks bubble up as ButtonBase.Click; recount after the binding has updated.
    $recount = [System.Windows.RoutedEventHandler]{ $script:Ui.Window.Dispatcher.BeginInvoke([action]{ Update-Selected }) | Out-Null }
    $u.GridChanges.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, $recount)

    # Live RAM strip: a cheap WMI read every 2 s.
    $script:LiveTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:LiveTimer.Interval = [TimeSpan]::FromSeconds(2)
    $script:LiveTimer.add_Tick({ Update-Strip })
    $script:LiveTimer.Start()
    Update-Strip

    # The indeterminate scan bar: one looping slide, shown only while scanning.
    $anim = New-Object System.Windows.Media.Animation.DoubleAnimation(-70, 240, [TimeSpan]::FromMilliseconds(1100))
    $anim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    # Started and stopped by Set-Busy: a looping animation keeps WPF drawing frames even when it is hidden.
    $script:BarAnim = $anim
    # Done stamps results in one at a time (fade 180 ms); skipped when Windows animations are off.
    $u.GridResults.add_LoadingRow({ param($s, $e)
        if (-not [System.Windows.SystemParameters]::ClientAreaAnimation) { return }
        $f = New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromMilliseconds(180))
        $f.BeginTime = [TimeSpan]::FromMilliseconds(70 * $e.Row.GetIndex())
        $e.Row.Opacity = 0; $e.Row.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $f) })
    # Keyboard: Space ticks or unticks the focused row (focus sits on the cell, not on the checkbox inside it).
    foreach ($g in @($u.GridChanges, $u.GridBloat)) { $g.add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Space' -and $s.SelectedItem) { Switch-RowTick $s $s.SelectedItem; $e.Handled = $true } }) }
    # Remove is armed only when something is ticked.
    $u.GridBloat.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{ $script:Ui.Window.Dispatcher.BeginInvoke([action]{ Update-BloatButton }) | Out-Null })

    $w.add_ContentRendered({ Set-OwnConsole $false; Start-GuiScan })
    # Never let the window close in the middle of a change: the worker would be torn down between record and write.
    $w.add_Closing({ param($s, $e) $j = $script:App.Job; if ($j -and $j.Writes) { $e.Cancel = $true; Write-GuiLog "Please wait: $($j.Name) is still running. Closing now could leave a change half-made." } })
    $w.add_Closed({ $script:LiveTimer.Stop(); $j = $script:App.Job; if ($j) { try { if (-not $j.Proc.HasExited) { $j.Proc.Kill() }; Remove-JobDir $j.Dir } catch { } } })
    if ($script:GuiHook) { & $script:GuiHook $w }
    [void]$w.ShowDialog()
}

# Started from RamAltman.cmd, the console behind the window only confuses people (and closing it would kill the window).
# Hide it while the window is open; a console the user opened themselves (no RAMALTMAN_LAUNCHER) is never touched.
# -Force: the text-menu fallback must be seen even when this console was started hidden ("Restart as administrator").
function Set-OwnConsole([bool]$visible, [switch]$Force) {
    if ($env:RAMALTMAN_LAUNCHER -ne '1' -and -not $Force) { return }
    try {
        if (-not ('RamAltman.Con' -as [type])) {
            Add-Type -Namespace RamAltman -Name Con -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);'
        }
        $h = [RamAltman.Con]::GetConsoleWindow()
        if ($h -ne [IntPtr]::Zero) { [void][RamAltman.Con]::ShowWindow($h, $(if ($visible) { 5 } else { 0 })) }
    } catch { }
}

function Write-GuiLog($m) {
    $t = $script:Ui.TxtLog
    if ($t.Text.Length -gt 100000) { $t.Text = $t.Text.Substring(50000) }
    # Separator goes before each line: a trailing newline would leave the last visible line blank.
    $t.AppendText(("{0}{1:HH:mm:ss}  {2}" -f $(if ($t.Text.Length) { "`r`n" } else { '' }), (Get-Date), $m)); $t.ScrollToEnd()
    $script:Ui.TxtStatus.Text = $m
}

function Set-Brush($el, $prop, $hex) { $el.$prop = $script:BrushConv.ConvertFromString($hex) }

function Test-Motion { [bool][System.Windows.SystemParameters]::ClientAreaAnimation }

function New-EaseOut { $e = New-Object System.Windows.Media.Animation.ExponentialEase; $e.EasingMode = 'EaseOut'; $e.Exponent = 5; $e }

function Show-FadeIn($el, $ms) {
    if (-not (Test-Motion)) { return }
    $f = New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromMilliseconds($ms)); $f.EasingFunction = New-EaseOut
    $el.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $f)
}

# The live bar glides to each new reading instead of jumping (starts from wherever it is, so rapid updates stay smooth).
function Move-Bar($bar, $to) {
    if (-not (Test-Motion)) { $bar.BeginAnimation([System.Windows.Controls.Primitives.RangeBase]::ValueProperty, $null); $bar.Value = $to; return }
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation($to, [System.Windows.Duration][TimeSpan]::FromMilliseconds(450)); $a.EasingFunction = New-EaseOut
    $bar.BeginAnimation([System.Windows.Controls.Primitives.RangeBase]::ValueProperty, $a)
}

function Set-Step($name, [switch]$NoAnim) {
    $u = $script:Ui; $script:App.Step = $name
    $pages = @{ Check = $u.PageCheck; Review = $u.PageReview; Done = $u.PageDone; Advanced = $u.PageAdvanced }
    # Hidden, not Collapsed: pages stay laid out, so a step change costs no layout and the slide is seen in full.
    foreach ($k in $pages.Keys) { $pages[$k].Visibility = if ($k -eq $name) { 'Visible' } else { 'Hidden' } }
    # Stepper: current = accent outline, finished = teal, ahead = dim. Advanced belongs to the Check step.
    $order = @{ Check = 0; Advanced = 0; Review = 1; Done = 2 }; $cur = $order[$name]; $i = 0
    foreach ($s in @(@($u.StepCheck, $u.StepCheckText), @($u.StepReview, $u.StepReviewText), @($u.StepDone, $u.StepDoneText))) {
        if ($i -eq $cur) { Set-Brush $s[0] 'BorderBrush' '#8B7CF6'; Set-Brush $s[0] 'Background' '#221E3D'; Set-Brush $s[1] 'Foreground' '#C9C1FF' }
        elseif ($i -lt $cur) { Set-Brush $s[0] 'BorderBrush' '#1F5F59'; Set-Brush $s[0] 'Background' '#12302D'; Set-Brush $s[1] 'Foreground' '#5EE0D3' }
        else { Set-Brush $s[0] 'BorderBrush' '#333338'; Set-Brush $s[0] 'Background' '#1C1C20'; Set-Brush $s[1] 'Foreground' '#8A8A93' }
        $i++
    }
    if ($NoAnim -or -not [System.Windows.SystemParameters]::ClientAreaAnimation) { return }   # respects "Show animations in Windows" off
    $p = $pages[$name]
    $ease = New-Object System.Windows.Media.Animation.ExponentialEase; $ease.EasingMode = 'EaseOut'; $ease.Exponent = 5
    $fade = New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromMilliseconds(180)); $fade.EasingFunction = $ease
    $slide = New-Object System.Windows.Media.Animation.DoubleAnimation(24, 0, [TimeSpan]::FromMilliseconds(180)); $slide.EasingFunction = $ease
    $p.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
    $p.RenderTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $slide)
}

function Update-Banner {
    $u = $script:Ui; $msg = $null; $showAdmin = $false
    if ($script:Managed) { $msg = 'This PC is managed by an organisation (work or school). RamAltman only reports here and changes nothing, so it never fights your IT settings.' }
    elseif ($script:UserMismatch) { $msg = 'RamAltman is running as a different account than the one signed in. Changes to your own settings and app removal are turned off, because they would land on the wrong account.' }
    elseif (-not $script:IsAdmin) { $msg = 'Some changes (services, telemetry tasks, system-wide settings) need administrator rights. They are shown but cannot be ticked.'; $showAdmin = $true }
    $u.Banner.Visibility = if ($msg) { 'Visible' } else { 'Collapsed' }
    $u.TxtBanner.Text = "$msg"
    $u.BtnAdmin.Visibility = if ($showAdmin) { 'Visible' } else { 'Collapsed' }
}

# The strip refreshes on the UI thread every 2 s: WMI takes ~100 ms (a visible hitch), GlobalMemoryStatusEx well under 1 ms.
function Get-LiveMem {
    if (-not ('RamAltman.Native' -as [type])) {
        try {
            Add-Type -Namespace RamAltman -Name Native -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct MEMSTAT { public uint dwLength; public uint dwMemoryLoad; public ulong ullTotalPhys; public ulong ullAvailPhys; public ulong ullTotalPageFile; public ulong ullAvailPageFile; public ulong ullTotalVirtual; public ulong ullAvailVirtual; public ulong ullAvailExtendedVirtual; }
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool GlobalMemoryStatusEx(ref MEMSTAT m);
'@
        } catch { }
    }
    if ('RamAltman.Native' -as [type]) {
        $m = New-Object RamAltman.Native+MEMSTAT; $m.dwLength = [Runtime.InteropServices.Marshal]::SizeOf($m)
        if ([RamAltman.Native]::GlobalMemoryStatusEx([ref]$m)) {
            return [pscustomobject]@{ Total = $m.ullTotalPhys / 1GB; Avail = $m.ullAvailPhys / 1GB; Commit = ($m.ullTotalPageFile - $m.ullAvailPageFile) / 1GB; Limit = $m.ullTotalPageFile / 1GB }
        }
    }
    $os = Get-CimInstance Win32_OperatingSystem
    [pscustomobject]@{ Total = $os.TotalVisibleMemorySize / 1MB; Avail = $os.FreePhysicalMemory / 1MB; Commit = ($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / 1MB; Limit = $os.TotalVirtualMemorySize / 1MB }
}

function Update-Strip {
    try {
        $lm = Get-LiveMem
        $total = $lm.Total; $avail = $lm.Avail; $commit = $lm.Commit; $limit = $lm.Limit
        $pct = 100 * $commit / $limit
        $u = $script:Ui
        $u.TxtRamTotal.Text = Format-GB $total; $u.TxtRamUsed.Text = Format-GB ($total - $avail); $u.TxtRamFree.Text = Format-GB $avail
        $u.TxtCommit.Text = "Committed memory  {0:N1} of {1:N1} GB" -f $commit, $limit
        $u.TxtCommitPct.Text = '{0:N0}%' -f $pct
        Move-Bar $u.BarCommit $pct
        Set-Brush $u.BarCommit 'Foreground' $(if ($pct -ge 85) { '#FFB703' } else { '#8B7CF6' })
        if ($script:App.Data) {
            $bad = ($pct -ge 85) -or ($script:App.Data.Pressure)
            $u.TxtHealth.Text = if ($bad) { 'Under pressure' } else { 'Healthy' }
            Set-Brush $u.TxtHealth 'Foreground' $(if ($bad) { '#FFB703' } else { '#2EC4B6' })
        }
    } catch { }
}

# Every check and every change runs in a short-lived child process so the window never freezes (a restore point alone
# can take 20 s+) and stays small: the Windows modules a check loads (Appx, Defender, firewall, CIM) cost ~150 MB that a
# RAM tool should not keep. When the job ends the child exits and Windows gets that memory back.
# The child is this same script, plainly: powershell -File RamAltman.ps1 -Worker <Check|Apply|Undo|RemoveApps|Report|Support> -JobDir <dir>.
# It runs one fixed branch, works out the gates itself (managed PC, other account, admin) and never takes code from the window.
# The job folder carries only data: ids or app names in, progress lines and a CLIXML result out. When elevated, the folder
# is created already locked to Administrators and SYSTEM, so a standard-user program cannot swap what the window reads.
function Start-GuiJob($Name, [string]$Kind, $Payload, [scriptblock]$OnDone, [switch]$Writes) {
    if ($script:App.Job) { Write-GuiLog 'Please wait: RamAltman is still busy.'; return $false }
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('RamAltman-' + [guid]::NewGuid().ToString('N'))
    try {
        if ($script:IsAdmin) {
            $acl = New-Object System.Security.AccessControl.DirectorySecurity
            $acl.SetAccessRuleProtection($true, $false)
            foreach ($sid in 'S-1-5-32-544', 'S-1-5-18') {
                $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier $sid), 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
            }
            [void][IO.Directory]::CreateDirectory($dir, $acl)
        } else { [void][IO.Directory]::CreateDirectory($dir) }
        if ($null -ne $Payload) { [IO.File]::WriteAllText((Join-Path $dir 'payload.json'), (ConvertTo-Json -InputObject @($Payload) -Compress)) }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Join-Path $PSHOME 'powershell.exe'
        $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script:EnginePath`" -Worker $Kind -JobDir `"$dir`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
    } catch { Write-GuiLog "$Name could not start: $($_.Exception.Message)"; Remove-JobDir $dir; return $false }
    $script:App.Job = @{ Name = $Name; Proc = $proc; Dir = $dir; Log = (Join-Path $dir 'progress.log'); Out = (Join-Path $dir 'result.xml'); Pos = 0; Started = Get-Date; OnDone = $OnDone; Writes = [bool]$Writes }
    Set-Busy $true
    if (-not $script:JobTimer) {
        $script:JobTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:JobTimer.Interval = [TimeSpan]::FromMilliseconds(120)
        $script:JobTimer.add_Tick({
            $j = $script:App.Job
            if (-not $j) { $script:JobTimer.Stop(); return }
            Read-JobProgress $j
            if (-not $j.Proc.HasExited) {
                $age = ((Get-Date) - $j.Started).TotalSeconds
                # A read-only job that hangs (a stuck WMI query, say) is stopped: nothing it does can be left half-made.
                if (-not $j.Writes -and $age -gt 120) { $j.TimedOut = $true; try { $j.Proc.Kill() } catch { } }
                # A change is never killed mid-write; just say it is still going.
                elseif ($j.Writes -and $age -gt 45 -and -not $j.Warned) { $j.Warned = $true; Write-GuiLog "$($j.Name) is still working (a restore point can take a minute or two). Please leave the window open." }
                return
            }
            $script:JobTimer.Stop(); $script:App.Job = $null
            Read-JobProgress $j
            $out = $null; $err = $null
            try {
                if ($j.TimedOut) { throw 'it took longer than 2 minutes and was stopped. Nothing was changed; try Check again' }
                if (-not (Test-Path -LiteralPath $j.Out)) { throw "the worker ended without a result (exit code $($j.Proc.ExitCode))" }
                $res = [Management.Automation.PSSerializer]::Deserialize([IO.File]::ReadAllText($j.Out))
                if (-not $res.Ok) { throw $res.Error }
                $all = @($res.Result)
                $out = if ($all.Count -eq 1) { $all[0] } elseif ($all.Count) { $all } else { $null }
            } catch { $err = $_.Exception.Message }
            $j.Proc.Dispose(); Remove-JobDir $j.Dir
            # An exception in a timer handler is swallowed silently by PowerShell: log it and always give the UI back.
            try {
                Set-Busy $false
                if ($err) { Write-GuiLog "$($j.Name) stopped: $err" }
                & $j.OnDone $out $err ((Get-Date) - $j.Started).TotalSeconds
            } catch {
                Write-GuiLog "$($j.Name) could not finish showing its result: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))"
                $script:Ui.Scanning.Visibility = 'Collapsed'
            }
        })
    }
    $script:JobTimer.Start()
    $true
}

# Tail the worker's progress file into the activity log; only whole lines, the rest waits for the next tick.
function Read-JobProgress($j) {
    if (-not (Test-Path -LiteralPath $j.Log)) { return }
    try {
        $fs = [IO.File]::Open($j.Log, 'Open', 'Read', 'ReadWrite')
        try { [void]$fs.Seek($j.Pos, 'Begin'); $buf = New-Object byte[] ($fs.Length - $j.Pos); $n = $fs.Read($buf, 0, $buf.Length) } finally { $fs.Dispose() }
        $last = [Array]::LastIndexOf($buf, [byte]10, [Math]::Max(0, $n - 1))
        if ($n -le 0 -or $last -lt 0) { return }
        $j.Pos += $last + 1
        foreach ($line in ([Text.Encoding]::UTF8.GetString($buf, 0, $last).Split("`n"))) { if ($line.Trim()) { Write-GuiLog $line.Trim() } }
    } catch { }
}

function Remove-JobDir($dir) {
    # Only ever our own RamAltman-<guid> folder under the temp path.
    if ($dir -and (Split-Path $dir -Leaf) -match '^RamAltman-[0-9a-f]{32}$') { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
}

function Set-Busy($busy) {
    $u = $script:Ui
    foreach ($b in @($u.BtnApply, $u.BtnBack, $u.BtnUndoDone, $u.BtnCheckAgain, $u.BtnUndoAll, $u.BtnRemoveApps, $u.BtnAdmin, $u.BtnSaveReport, $u.BtnSaveSupport, $u.BtnAdvBack, $u.BtnAdvanced)) {
        if ($busy) { $b.Tag = $b.IsEnabled; $b.IsEnabled = $false } elseif ($null -ne $b.Tag) { $b.IsEnabled = [bool]$b.Tag; $b.Tag = $null }
    }
    $u.GridChanges.IsEnabled = -not $busy
    $u.Taskbar.ProgressState = if ($busy) { 'Indeterminate' } else { 'None' }
    foreach ($bar in @($u.ScanBar, $u.ApplyBar)) { $bar.RenderTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $(if ($busy) { $script:BarAnim } else { $null })) }
    $u.ApplyBusy.Visibility = if ($busy -and $script:App.Step -eq 'Review') { 'Visible' } else { 'Collapsed' }
    $u.Window.Cursor = if ($busy) { [System.Windows.Input.Cursors]::AppStarting } else { $null }
    if (-not $busy) { Update-BloatButton }
}

function Start-GuiScan {
    $u = $script:Ui
    $ok = Start-GuiJob 'Check' 'Check' $null {
        param($out, $err, $secs)
        $script:Ui.Scanning.Visibility = 'Collapsed'
        if ($out) { Write-GuiLog ("Check finished in {0:N1}s. Nothing was changed." -f $secs); Show-ScanData $out }
        else { $script:Ui.TxtVerdict.Text = 'The check could not finish.'; $script:Ui.TxtVerdictSub.Text = 'See the activity log below. Nothing was changed.' }
    }
    if (-not $ok) { return }
    $u.Scanning.Visibility = 'Visible'; $u.BtnReview.IsEnabled = $false
    $u.TxtVerdict.Text = 'Checking your PC...'
    $u.TxtVerdictSub.Text = 'Reading memory, startup apps and Windows settings. Nothing is changed.'
    Write-GuiLog 'Checking (read-only)...'
}

function Show-ScanData($d) {
    $u = $script:Ui; $script:App.Data = $d; $m = $d.M
    # The result arriving is the one moment worth marking: verdict and findings fade up together (200 ms).
    foreach ($el in @($u.TxtVerdict, $u.TxtVerdictSub, $u.ListFindings, $u.GridApps)) { Show-FadeIn $el 200 }
    # Verdict: one sentence and the reason, never a score.
    if (-not $m) { $u.TxtVerdict.Text = 'Memory could not be read on this PC.'; $u.TxtVerdictSub.Text = 'Windows did not answer the memory query. The rest of the check still ran.' }
    elseif ($d.Pressure) {
        $u.TxtVerdict.Text = 'Your PC is short on memory right now.'
        $u.TxtVerdictSub.Text = ("Apps have reserved {0:N0}% of what Windows can give them. {1} alone holds {2:N1} GB." -f $d.CommitPct, $d.Top.App, ($d.Top.MB / 1024))
    } else {
        $u.TxtVerdict.Text = 'Your RAM is fine.'
        $u.TxtVerdictSub.Text = ("{0:N1} GB is free or reusable cache. Windows keeps spare RAM as cache on purpose, so a 'RAM cleaner' would only slow you down." -f $m.AvailGB)
    }
    $total = if ($m) { $m.TotalGB * 1024 } else { 0 }
    $u.GridApps.ItemsSource = @($d.Groups | Select-Object -First 12 | ForEach-Object {
        [pscustomobject]@{ App = $_.App; Procs = $_.Procs; MB = $_.MB; Size = $(if ($_.MB -ge 1024) { '{0:N1} GB' -f ($_.MB / 1024) } else { "$($_.MB) MB" }); Share = $(if ($total) { '{0:N0}%' -f (100 * $_.MB / $total) } else { '' }) } })

    # What we found: ranked actions, then diagnosis warnings, then any checks that could not run.
    $u.ListFindings.Children.Clear()
    foreach ($a in $d.Acts) { Add-Finding $a.Tone $a.Title $a.Detail }
    foreach ($n in ($d.Notes | Where-Object Tone -eq 'warn')) { Add-Finding 'warn' 'Worth a look' $n.Text }
    if ($d.Fail.Count) { Add-Finding 'unknown' 'Some checks could not run' (($d.Fail | Select-Object -First 3) -join '; ') }
    $lockedPend = @($d.Pend | Where-Object { Get-Block $_ }).Count
    if ($u.ListFindings.Children.Count -eq 0 -and $lockedPend) { Add-Finding 'info' "$(Format-Count $lockedPend 'change') possible, but not from here" $(if ($script:Managed) { 'This PC is managed by an organization, so RamAltman only reports.' } elseif ($script:UserMismatch) { 'The changes would land on another account. See the note above.' } else { 'They need administrator rights. Use Restart as administrator above.' }) }
    elseif ($u.ListFindings.Children.Count -eq 0) { Add-Finding 'ok' 'Nothing needs doing' 'This PC is already lean. Come back when it feels slow.' }
    foreach ($n in ($d.Notes | Where-Object Tone -eq 'ok')) { Add-Finding 'ok' 'Memory hardware' $n.Text }

    # Review rows: pending changes; safe ones pre-ticked, Medium opt-in, blocked ones shown but locked.
    $script:App.Rows = @($d.Pend | ForEach-Object {
        $why = Get-Block $_
        [pscustomobject]@{ IsSelected = ((-not $why) -and $_.Risk -eq 'Low'); CanSelect = (-not $why); Id = $_.Id; Desc = $_.Desc; Loses = (Get-Loses $_); Risk = $_.Risk
            RiskText = $(if ($_.Risk -eq 'Low') { 'Low' } else { 'Medium' }); Status = $(if ($why) { $why.Substring(0, 1).ToUpper() + $why.Substring(1) } else { 'Ready' }); Tweak = $_ } } |
        Sort-Object @{ e = { -not $_.CanSelect } }, @{ e = { $_.Risk -ne 'Low' } })
    $u.GridChanges.ItemsSource = $script:App.Rows
    $ready = @($script:App.Rows | Where-Object CanSelect).Count
    $u.BtnReview.IsEnabled = $true
    $u.BtnReview.Content = if ($ready) { 'Review ' + (Format-Count $ready 'change') } else { 'Check again' }
    $locked = $script:App.Rows.Count - $ready
    $u.TxtCheckNote.Text = if ($script:Managed -and $locked) { 'RamAltman changes nothing on a managed PC. This check is for information only.' }
        elseif ($script:UserMismatch -and $locked) { "Blocked here: $(Format-Count $locked 'change') would land on another account. See the note above." }
        elseif ($locked -and -not $script:IsAdmin) { "$locked more $(if ($locked -eq 1) { 'needs' } else { 'need' }) administrator rights. Use 'Restart as administrator' above." }
        elseif ($locked) { "$locked more $(if ($locked -eq 1) { 'is' } else { 'are' }) not available on this PC (see Status in Review)." }
        elseif (-not $ready) { 'Nothing needs changing. Check again whenever the PC feels slow.' } else { '' }
    Update-Selected

    # Advanced tabs
    $u.GridStartup.ItemsSource = @($d.Items | Sort-Object @{ e = { -not $_.Enabled } }, Name | ForEach-Object {
        [pscustomobject]@{ Name = $_.Display; State = $(if ($_.Enabled) { 'On at sign-in' } else { 'Off' }); MemMB = $_.MemMB; Mem = $(if ($_.MemMB) { "$($_.MemMB) MB" } else { '-' })
            Advice = $(if (-not $_.Enabled) { 'Already off.' } elseif ($_.Risk -eq 'Low') { 'Can wait: open it yourself when needed.' } elseif ($_.Risk) { 'Can wait, but it runs a background service you may rely on.' } else { 'Left alone: may be a driver, security or sync tool.' }) } })
    $script:App.BloatRows = @($d.Bloat | ForEach-Object { [pscustomobject]@{ IsSelected = $false; Name = $_.Name; Friendly = $(if ($script:BloatNames[$_.Name]) { $script:BloatNames[$_.Name] } else { $_.Name -replace '^(Microsoft\.|MicrosoftCorporationII\.|Clipchamp\.)', '' }) } })
    $u.GridBloat.ItemsSource = $script:App.BloatRows
    $u.TxtBloatEmpty.Visibility = if ($script:App.BloatRows.Count) { 'Collapsed' } else { 'Visible' }
    Update-BloatButton
    $u.GridSecurity.ItemsSource = @($d.Checks | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Detail = $_.Detail; Mark = $(if ($null -eq $_.Ok) { 'unknown' } elseif ($_.Ok) { 'ok' } else { 'warn' }) } })
    Show-History
    Update-Strip
}

function Add-Finding($tone, $title, $detail) {
    $glyph = @{ warn = [char]0xE7BA; info = [char]0xE946; ok = [char]0xE73E; unknown = [char]0xE9CE }[$tone]
    $color = @{ warn = '#FFB703'; info = '#8B7CF6'; ok = '#2EC4B6'; unknown = '#A1A1AA' }[$tone]
    $row = New-Object System.Windows.Controls.Grid
    $row.Margin = New-Object System.Windows.Thickness(0, 8, 0, 8)
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::Auto
    [void]$row.ColumnDefinitions.Add($c0); [void]$row.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
    $ic = New-Object System.Windows.Controls.TextBlock
    $ic.Text = "$glyph"; $ic.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe MDL2 Assets'); $ic.FontSize = 16; $ic.Margin = New-Object System.Windows.Thickness(0, 1, 12, 0)
    Set-Brush $ic 'Foreground' $color
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.SetValue([System.Windows.Controls.Grid]::ColumnProperty, 1)
    $t1 = New-Object System.Windows.Controls.TextBlock
    $t1.Text = $title; $t1.FontWeight = [System.Windows.FontWeights]::SemiBold; $t1.FontSize = 13; $t1.TextWrapping = 'Wrap'
    $t2 = New-Object System.Windows.Controls.TextBlock
    $t2.Text = $detail; $t2.FontSize = 12; $t2.TextWrapping = 'Wrap'; $t2.Margin = New-Object System.Windows.Thickness(0, 3, 0, 0)
    Set-Brush $t2 'Foreground' '#A1A1AA'
    [void]$sp.Children.Add($t1); [void]$sp.Children.Add($t2)
    [void]$row.Children.Add($ic); [void]$row.Children.Add($sp)
    [void]$script:Ui.ListFindings.Children.Add($row)
}

function Find-VisualChild($el, [type]$type) {
    for ($i = 0; $i -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el); $i++) {
        $c = [System.Windows.Media.VisualTreeHelper]::GetChild($el, $i)
        if ($c -is $type) { return $c }
        $r = Find-VisualChild $c $type; if ($r) { return $r }
    }
}

# Toggle through the row's own CheckBox so the binding, the gates (IsEnabled) and the counts all stay in one path.
function Switch-RowTick($grid, $item) {
    $row = $grid.ItemContainerGenerator.ContainerFromItem($item)
    if (-not $row) { return }
    $cb = Find-VisualChild $row ([System.Windows.Controls.CheckBox])
    if ($cb -and $cb.IsEnabled) { $cb.IsChecked = -not $cb.IsChecked; Update-Selected; Update-BloatButton }
}

function Update-BloatButton {
    $n = @($script:App.BloatRows | Where-Object IsSelected).Count
    $b = $script:Ui.BtnRemoveApps
    if ($script:App.Job) { return }
    $b.IsEnabled = ($n -gt 0) -and -not ($script:Managed -or $script:UserMismatch)
    $b.Content = if ($n) { 'Remove ' + (Format-Count $n 'app') } else { 'Remove ticked apps' }
}

function Update-Selected {
    $sel = @($script:App.Rows | Where-Object { $_.IsSelected -and $_.CanSelect })
    $med = @($sel | Where-Object { $_.Risk -ne 'Low' }).Count
    $u = $script:Ui
    $u.BtnApply.IsEnabled = ($sel.Count -gt 0)
    $u.BtnApply.Content = if ($sel.Count) { 'Apply ' + (Format-Count $sel.Count 'change') } else { 'Apply changes' }
    $u.TxtReviewTitle.Text = 'Review ' + (Format-Count @($script:App.Rows | Where-Object CanSelect).Count 'change')
    $u.TxtSelected.Text = "$($sel.Count) ticked" + $(if ($med) { ", including $med Medium-risk" } else { '' }) + $(if ($script:IsAdmin) { '. A restore point is created first when Windows allows it.' } else { '.' })
}

function Invoke-GuiApply {
    $sel = @($script:App.Rows | Where-Object { $_.IsSelected -and $_.CanSelect })
    if (-not $sel.Count) { return }
    $lines = ($sel | Select-Object -First 12 | ForEach-Object { " - $($_.Desc)" }) -join "`n"
    if ($sel.Count -gt 12) { $lines += "`n - and $($sel.Count - 12) more" }
    if (-not (Confirm-Action "Apply $(Format-Count $sel.Count 'change')?`n`n$lines`n`nEach one is recorded first, so Undo can restore it exactly.")) { return }
    $script:App.Applying = $sel
    # Only ids cross over: the worker rebuilds each change from its own catalog and re-checks the gates against the real state.
    $ok = Start-GuiJob 'Apply' 'Apply' @($sel | ForEach-Object Id) {
        param($out, $err, $secs)
        Show-ApplyResults $script:App.Applying $out $err
    } -Writes
    if ($ok) {
        $script:Ui.TxtSelected.Text = "Applying $(Format-Count $sel.Count 'change')" + $(if ($script:IsAdmin) { ', creating a restore point first. This can take a minute.' } else { '...' })
        Write-GuiLog "Applying $(Format-Count $sel.Count 'change')..."
    }
}

function Show-ApplyResults($sel, $out, $err) {
    $u = $script:Ui
    try { Load-Log } catch { }
    $logged = @($script:Log.Entries | ForEach-Object Id)
    $byId = @{}; foreach ($r in @($out)) { if ($r -and $r.Id) { $byId[$r.Id] = $r } }
    $rows = @(foreach ($r in $sel) {
        $res = $byId[$r.Id]
        $label = $null
        if ($res -and -not $res.Error) { $state = 'done'; if ($logged -contains $r.Id) { $note = 'Recorded in the undo log.' } else { $label = 'Already set'; $note = 'Windows was already set this way; nothing to change.' } }
        elseif ($res -and "$($res.Error)" -like 'blocked:*') { $state = 'skipped'; $why = "$($res.Error)".Substring(8).Trim(); $note = 'Not attempted: ' + $why + '.' }
        elseif ($res) { $state = 'failed'; $note = "$($res.Error). Rolled back, nothing was left half-changed." }
        else { $state = 'failed'; $note = 'Not reached' + $(if ($err) { ": $err" } else { '.' }) }
        [pscustomobject]@{ State = $state; Result = $(if ($label) { $label } else { @{ done = 'Done'; skipped = 'Skipped'; failed = 'Not changed' }[$state] }); Desc = $r.Desc; Note = $note; Id = $r.Id; Changed = ($state -eq 'done' -and -not $label) }
    })
    $ok = @($rows | Where-Object Changed).Count; $same = @($rows | Where-Object { $_.State -eq 'done' -and -not $_.Changed }).Count; $skip = @($rows | Where-Object State -eq 'skipped').Count; $bad = @($rows | Where-Object State -eq 'failed').Count
    $u.GridResults.ItemsSource = $rows
    $parts = @(); if ($ok) { $parts += "$ok applied" }; if ($same) { $parts += "$same already set" }; if ($skip) { $parts += "$skip skipped" }; if ($bad) { $parts += "$bad not changed" }
    $u.TxtDoneTitle.Text = if ($same -or $skip -or $bad) { 'Done: ' + ($parts -join ', ') + '.' } else { 'Done: ' + (Format-Count $ok 'change') + ' applied.' }
    if ($bad) { $u.Taskbar.ProgressValue = 1; $u.Taskbar.ProgressState = 'Error' }
    $restart = @($rows | Where-Object { $_.Changed -and $_.Id -match '^(startup|svc):' }).Count
    $u.TxtDoneSub.Text = if (-not $ok) { 'Nothing was changed, so there is nothing to restart or undo.' }
        else { $(if ($restart) { 'Restart your PC to finish: startup and service changes apply from the next sign-in. ' } else { 'Most take effect right away; a few after you sign out or reopen the app. ' }) + 'You can undo them at any time from Advanced.' }
    Write-GuiLog ('Result: ' + ($parts -join ', ') + '.')
    Show-History
    Set-Step 'Done'
}

function Invoke-GuiUndo {
    Load-Log
    $n = $script:Log.Entries.Count
    if (-not $n) { Write-GuiLog 'Nothing to undo.'; return }
    if (-not (Confirm-Action "Undo all $(Format-Count $n 'change') RamAltman made?`n`nEach setting goes back exactly as it was before. Removed apps are not affected.")) { return }
    $script:App.UndoCount = $n
    $ok = Start-GuiJob 'Undo' 'Undo' $null {
        param($out, $err, $secs)
        $n = $script:App.UndoCount
        if ($err) { } elseif ($out) { Write-GuiLog "$(Format-Count $out 'change') could not be undone; they stay in the history." }
        else { Write-GuiLog "All $(Format-Count $n 'change') undone. Restart to finish restoring startup and service settings." }
        Show-History
        Set-Step 'Check'; Start-GuiScan
    } -Writes
    if ($ok) { Write-GuiLog "Undoing $(Format-Count $n 'change')..." }
}

function Show-History {
    try { Load-Log } catch { }
    $rows = @($script:Log.Entries | ForEach-Object { [pscustomobject]@{ Time = ("$($_.Time)" -replace 'T', '  '); Id = $_.Id; Kind = $_.Kind } })
    [array]::Reverse($rows)
    $u = $script:Ui
    $u.GridHistory.ItemsSource = $rows
    $u.TxtHistoryEmpty.Visibility = if ($rows.Count) { 'Collapsed' } else { 'Visible' }
    $u.BtnUndoAll.IsEnabled = ($rows.Count -gt 0)
    $u.BtnUndoDone.IsEnabled = ($rows.Count -gt 0)
}

function Invoke-GuiRemoveApps {
    if ($script:Managed -or $script:UserMismatch) { Write-GuiLog 'App removal is blocked on this PC.'; return }
    $sel = @($script:App.BloatRows | Where-Object IsSelected)
    if (-not $sel.Count) { Write-GuiLog 'Tick the apps to remove first.'; return }
    $list = ($sel | ForEach-Object { " - $($_.Friendly)" }) -join "`n"
    if (-not (Confirm-Action "Remove $(Format-Count $sel.Count 'app') for your account?`n`n$list`n`nUndo cannot bring these back. You can reinstall them from the Microsoft Store." 'Remove apps')) { return }
    # Remove-BloatApps itself refuses anything that is not on the built-in list.
    $ok = Start-GuiJob 'Remove apps' 'RemoveApps' @($sel | ForEach-Object Name) {
        param($out, $err, $secs)
        foreach ($r in @($out)) { if ($r) { Write-GuiLog $(if ($r.Ok) { "Removed $($r.Name)." } else { "Could not remove $($r.Name): $($r.Error)" }) } }
        Start-GuiScan
    } -Writes
    if ($ok) { Write-GuiLog "Removing $(Format-Count $sel.Count 'app')..." }
}

# A report runs a full check, so it goes through the worker like everything else (no freeze, no modules left in the window).
function Save-GuiReport([switch]$WithLog) {
    $ok = Start-GuiJob 'Save report' $(if ($WithLog) { 'Support' } else { 'Report' }) $null {
        param($out, $err, $secs)
        if ($out -and (Test-Path -LiteralPath "$out")) { Write-GuiLog "Saved on this PC only (nothing is uploaded): $out"; Start-Process explorer.exe "/select,`"$out`"" }
    }
    if ($ok) { Write-GuiLog 'Writing the report (read-only check)...' }
}

function Restart-GuiAsAdmin {
    try {
        Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ErrorAction Stop -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$script:EnginePath`" -Gui"
        $script:Ui.Window.Close()   # the new window waits for this one to release the lock
    } catch { Write-GuiLog 'Staying as a standard user (administrator rights were not granted).' }
}

# The child side of Start-GuiJob. One fixed branch per job kind; the only input is data (ids or app names).
function Invoke-Worker($kind, $dir) {
    $script:JobLog = Join-Path $dir 'progress.log'
    $script:LogSink = { param($m, $c) [IO.File]::AppendAllText($script:JobLog, "$m".Trim() + "`n") }
    $res = @{ Ok = $false; Error = 'the worker stopped before it finished' }
    try {
        try { Initialize-Environment } catch { $script:Managed = $true }   # same fail-safe as the normal start: unsure means report-only
        Load-Log
        $pf = Join-Path $dir 'payload.json'
        $payload = if (Test-Path -LiteralPath $pf) { @([IO.File]::ReadAllText($pf) | ConvertFrom-Json) } else { @() }
        $r = switch ($kind) {
            'Check' { Get-ScanData }
            'Apply' { Invoke-ApplySet @(Get-Catalog | Where-Object { $payload -contains $_.Id }) }
            'Undo' { Invoke-UndoAll }
            'RemoveApps' { if ($script:Managed -or $script:UserMismatch) { throw 'app removal is blocked on this PC' }; Remove-BloatApps $payload }
            'Report' { $script:LogSink = $null; Save-Report -Quiet 6>$null }
            'Support' { $script:LogSink = $null; Save-Report -WithLog -Quiet 6>$null }
            default { throw "unknown job '$kind'" }
        }
        $res = @{ Ok = $true; Result = @($r) }
    } catch { $res = @{ Ok = $false; Error = $_.Exception.Message } }
    [IO.File]::WriteAllText((Join-Path $dir 'result.xml'), [Management.Automation.PSSerializer]::Serialize($res, 8))
}

function Initialize-Environment {
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { Say 'PowerShell is in a restricted language mode (policy/AppLocker). RamAltman cannot run here.' Red; exit 2 }
    $os = Get-CimInstance Win32_OperatingSystem
    if ($os.ProductType -ne 1) { Say 'Windows Server / domain controllers are not supported.' Red; exit 2 }
    $script:Build = [int]$os.BuildNumber; $script:OsName = $os.Caption
    $cs = Get-CimInstance Win32_ComputerSystem
    if ($cs.PartOfDomain) { $script:Managed = $true }
    # Windows ships built-in enrollment entries ("Local/Cloud/Deploy Authority") on every PC, so only a discovery URL or UPN means a real MDM/Intune enrollment.
    try { if (Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' -ErrorAction Stop | Where-Object { (Get-RegVal $_.PSPath 'DiscoveryServiceFullURL') -or (Get-RegVal $_.PSPath 'UPN') }) { $script:Managed = $true } } catch { }
    try { if ((dsregcmd /status 2>$null | Out-String) -match 'AzureAdJoined\s*:\s*YES') { $script:Managed = $true } } catch { }
    # After "over the shoulder" elevation the process runs as the admin: HKCU, LOCALAPPDATA and the app list would be the admin's, not the user's.
    if ($script:IsAdmin -and $cs.UserName -and ($cs.UserName -ne [Security.Principal.WindowsIdentity]::GetCurrent().Name)) { $script:UserMismatch = $true }
}
if ($Lib) { return }   # loaded as a library (smoke test, tools): define everything, run nothing
if ($Worker) { Invoke-Worker $Worker $JobDir; exit }   # child of the window; the window holds the lock
if (-not $Selftest) { try { Initialize-Environment } catch { Say "Could not fully check this PC ($($_.Exception.Message)); continuing read-only." Yellow; $script:Managed = $true } }
if ($Apply -or $Undo -or (-not ($Scan -or $Report -or $Support -or $Selftest))) {
    # An elevated RamAltman's lock can refuse a standard-user process even the right to open it: that also means 'already open'.
    try { $script:Mutex = New-Object System.Threading.Mutex($false, 'Local\RamAltmanLock') } catch { $script:Mutex = $null }
    # Wait briefly: "Restart as administrator" starts the new window just before the old one closes.
    $got = $false; if ($script:Mutex) { try { $got = $script:Mutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $got = $true } }
    if (-not $got) {
        # A second double-click should bring the open window forward, not print to a console that is about to close.
        if ($script:WantGui) {
            $shown = $false
            try { Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.Interaction]::AppActivate('RamAltman - memory check-up'); $shown = $true } catch { }
            if (-not $shown) { try { Add-Type -AssemblyName PresentationFramework; [void][System.Windows.MessageBox]::Show('RamAltman is already open in another window.', 'RamAltman') } catch { } }
        }
        Say 'Another RamAltman window is already open. Close it first.' Yellow; exit 3
    }
}
if ($Selftest) { Invoke-Selftest }
elseif ($Undo) { Load-Log; [void](Invoke-UndoAll) }
elseif ($Apply) { Load-Log; Invoke-Apply }
elseif ($Report) { Load-Log; Save-Report }
elseif ($Support) { Load-Log; Save-Report -WithLog }
elseif ($Scan) { Load-Log; Invoke-Scan }
elseif ($Menu) { Load-Log; Invoke-Menu }
else {
    Load-Log
    try { Invoke-Gui } catch { Set-OwnConsole $true -Force; Say "The window could not open ($($_.Exception.Message)). Opening the text menu instead." Yellow; Invoke-Menu }
}
