# RamAltman web launcher. Run in PowerShell:
#   irm https://raw.githubusercontent.com/Hackmaass/Ram_Altman/main/install.ps1 | iex
# It downloads RamAltman.ps1 into %LOCALAPPDATA%\RamAltman\app and opens the RamAltman window, asking for administrator
# rights (say No and it still works, with fewer changes available). This launcher is the only part that uses the network;
# RamAltman itself never does. To remove it later, delete the %LOCALAPPDATA%\RamAltman folder.
& {
    $ErrorActionPreference = 'Stop'
    # Windows PowerShell 5.1 may default to TLS 1.0, which GitHub refuses.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $url = 'https://raw.githubusercontent.com/Hackmaass/Ram_Altman/main/RamAltman.ps1'
    $dir = Join-Path $env:LOCALAPPDATA 'RamAltman\app'
    $ps1 = Join-Path $dir 'RamAltman.ps1'
    $tmp = "$ps1.download"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Write-Host 'Downloading RamAltman...' -ForegroundColor Cyan
    Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
    # Only replace the saved copy with something that is really the script (not an error page).
    $text = [IO.File]::ReadAllText($tmp)
    if (-not $text.StartsWith('#Requires -Version 5.1') -or -not $text.Contains('RamAltman')) { Remove-Item -LiteralPath $tmp -Force; throw 'The download did not look like RamAltman.ps1. Nothing was run.' }
    Move-Item -LiteralPath $tmp -Destination $ps1 -Force
    Write-Host "Saved to $ps1" -ForegroundColor DarkGray

    $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$ps1`"")
    $exe = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Write-Host 'Opening RamAltman. Windows will ask for administrator rights; checking changes nothing.' -ForegroundColor Cyan
    try { Start-Process -FilePath $exe -ArgumentList $psArgs -Verb RunAs | Out-Null }
    catch {
        Write-Host 'Continuing without administrator rights: the check works, and your own settings can still be changed.' -ForegroundColor Yellow
        Start-Process -FilePath $exe -ArgumentList $psArgs | Out-Null
    }
}
