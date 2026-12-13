@echo off
rem Runs RamAltman.ps1 elevated (needed for system-wide tweaks). Default mode is the RamAltman window; -Menu gives the text menu.
if exist "%~dp0RamAltman.ps1" goto :found
echo RamAltman.ps1 was not found next to this file.
echo If you opened this from inside a zip, extract the whole zip to a folder first.
pause
exit /b 1
:found
rem fltmc succeeds only when elevated and, unlike "net session", does not depend on the Server service.
fltmc >nul 2>&1 && goto :run
set "ARGS=%*"
if "%~1"=="" set "ARGS=-Gui"
rem Double any apostrophes (C:\Users\O'Brien) so they survive PowerShell's single-quoted strings.
set "ARGS=%ARGS:'=''%"
set "SELF=%~f0"
set "SELF=%SELF:'=''%"
echo Requesting administrator rights. Reports change nothing; Apply asks before every change.
powershell -NoProfile -Command "try { Start-Process -FilePath '%SELF%' -ArgumentList '%ARGS%' -Verb RunAs -ErrorAction Stop } catch { exit 1 }"
if errorlevel 1 goto :noadmin
exit /b
:noadmin
echo Continuing without administrator rights: reports work, and only your own per-user settings can be changed.
:run
rem Tells the window it may hide this console while it is open.
set "RAMALTMAN_LAUNCHER=1"
powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0RamAltman.ps1" %*
rem The window needs no "press a key" prompt; console modes keep it so their output stays readable.
if "%~1"=="" exit /b
if /i "%~1"=="-Gui" exit /b
echo.
pause
