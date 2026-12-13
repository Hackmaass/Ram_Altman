# RamAltman

A small, readable Windows tool that makes a PC leaner, quieter in the background and a little more secure, without guesswork or risky "optimizer" tricks. Every change it makes can be undone.

## What it is

- One PowerShell script (`RamAltman.ps1`) plus a launcher (`RamAltman.cmd`). Double-click the launcher for a simple window; every feature also works from the command line.
- No installer, no dependencies, no network access, no telemetry.
- Read-only by default. It only changes something after you review the list and say yes.
- Every change is recorded first, so Undo can put things back exactly as they were.

## What it is not

- Not a "RAM cleaner". It does not free memory by force. (See "What we refuse to do" below.)
- Not a promise of a specific number of megabytes saved. Results vary by machine.
- Not an antivirus, an updater or a registry cleaner.

## Quick start

1. Download `RamAltman.ps1` and `RamAltman.cmd` into the same folder.
2. Optional but encouraged: open `RamAltman.ps1` in Notepad and read it. It is meant to be read.
3. Double-click `RamAltman.cmd`. It asks for administrator rights (say No and it still works, with fewer changes available) and opens the RamAltman window, which runs a read-only check.
4. Read the verdict at the top. If it says your RAM is fine, it probably is.
5. To make the suggested changes, click **Review changes**, untick anything you want to keep, and click **Apply**. Only Low-risk changes are ticked for you.
6. Changed your mind? **Undo all changes** is on the Done screen and under **Advanced options > Change history**.

The launcher runs the script with `-ExecutionPolicy Bypass` for that one process only. It does not change your system's execution policy.

## Modes

| Command | What it does | Changes anything? |
|---|---|---|
| `RamAltman.ps1 -Scan` | Reports memory pressure, top memory users by app, startup items, and which tweaks would apply. | No |
| `RamAltman.cmd` (no arguments) | Opens the RamAltman window: a guided check-up (Check, Review, Done) with a live RAM strip. Only Low-risk changes are pre-ticked, and every apply asks first (the default answer is No). Advanced options has startup apps, preinstalled app removal, security checks, change history, Undo and saved reports. | Yes, except app removal (reinstall from the Microsoft Store) |
| `RamAltman.cmd -Menu` | The same features as a text menu in the console. If the window cannot open, RamAltman falls back to this menu. | Same as above |
| `RamAltman.ps1 -Report` | Prints the report and saves it as a text file under `%LOCALAPPDATA%\RamAltman\reports`. | n/a (read-only) |
| `RamAltman.ps1 -Support` | Same, plus your undo log, for sharing when you ask for help. Saved locally; nothing is uploaded. | n/a (read-only) |
| `RamAltman.ps1 -Apply` | Shows a preview, asks for confirmation per category, then applies. | Yes, after you confirm |
| `RamAltman.ps1 -Apply -Yes` | Same, without prompts. Applies Low-risk changes only; Medium-risk ones need `-Only`. | Yes |
| `RamAltman.ps1 -Apply -Only id1,id2` | Applies only the listed tweak ids. | Yes |
| `RamAltman.ps1 -Undo` | Restores every value recorded in the undo log. | Yes, back to before |
| `RamAltman.ps1 -Selftest` | Tests apply and undo against a scratch registry key and checks that Scan writes nothing. | Only a scratch test key, which it removes |

## When it will not make changes

RamAltman checks the PC first and says plainly why it holds back:

- **Domain-joined, Azure AD-joined or MDM/Intune-managed PCs:** report-only, so it does not fight your IT department's policies.
- **Elevated as a different account** (for example a parent typing an admin password on a child's PC): only machine-wide changes are allowed. Per-user changes and app removal are blocked, because they would land on the wrong account.
- **Windows Server and restricted PowerShell modes:** refused.
- **Windows 10:** Windows 11-only tweaks (Widgets, Chat button) are left out.
- **Not admin:** system-wide tweaks are listed as "needs admin" and skipped.

Every proposed change shows a "you lose" line, and Medium-risk changes always ask separately.

## How it reads memory

Windows deliberately fills spare RAM with cache, because unused RAM is wasted RAM. So "% used" in Task Manager is not a useful warning sign. RamAltman looks at commit charge, truly available memory and hard page faults instead, which show real memory pressure.

Example from the author's own PC: 24 GB installed, 59% "used", but about 9.5 GB of that was standby cache Windows can hand back instantly. Brave was running 22 processes using 4.7 GB. RamAltman's verdict: no real memory pressure, your RAM is fine. The most useful advice was about browser tabs, not system settings.

## What it changes

Changes are grouped into categories. In the window you tick them one by one; on the command line (`-Apply`) you confirm each category separately.

1. **Startup** - turns off auto-start for non-essential apps, showing how much memory each one uses. It uses the same switch as Task Manager's Startup tab. Nothing is deleted.
2. **Services** - sets a short, vetted list of services (for example `DiagTrack`, `dmwappushservice`) to Manual. Never Disabled. Manual means Windows can still start them if something needs them.
3. **Background and telemetry** - telemetry scheduled tasks, Game DVR, background apps, Widgets and Copilot prompts, Delivery Optimization peer-to-peer sharing, Edge startup boost and background mode.
4. **Harden** - checks Defender real-time and PUA protection, firewall on all profiles, SMB1, UAC, Remote Desktop and BitLocker. In this version they are report-only: RamAltman tells you what is off and where to fix it, and changes nothing.
5. **Advice only** - for example, turning on Memory Saver in Brave or Chrome. RamAltman makes no change here; it tells you where the setting is.

## How to undo

Before every change, RamAltman writes the old value (or the fact that it did not exist) to:

```
%LOCALAPPDATA%\RamAltman\undo-log.json
```

Click **Undo all changes** in the window, or run `RamAltman.cmd -Undo`, to restore all of it. After a complete undo the log is kept in the same folder, renamed with the date, for your records.

As a second safety net, RamAltman tries to create a System Restore point before applying. This needs administrator rights and System Restore turned on, and Windows allows only one per 24 hours. RamAltman checks whether a restore point was actually created and tells you plainly if it was not. The undo log is the main safety net either way.

## What we refuse to do, and why

- **Flush the standby list or trim working sets ("RAM cleaners").** This throws away cache Windows built on purpose. The numbers look better for a moment, then Windows has to read everything back from disk, so the PC gets slower.
- **Disable SysMain (Superfetch), memory compression or the pagefile.** These help low-RAM machines. Turning them off usually makes things worse and can cause crashes.
- **Touch Defender or Windows Update.** Your security should not get weaker so a number looks better.
- **Apply registry folklore** like `LargeSystemCache`. Old advice for old Windows versions, with no benefit on a modern desktop.
- **Disable "all non-Microsoft services".** Too blunt; it breaks drivers, VPNs and backup tools.
- **Kill processes, delete files or edit third-party apps.** Ever.

## Measuring the result

Reboot after applying, then run `-Scan` again. RamAltman prints a before-and-after report using commit charge, number of idle background processes and number of startup items. Gains depend on what was running before; on an already lean PC they may be small, and the report will say so.

## Requirements

- Windows 10 or Windows 11.
- Windows PowerShell 5.1, which is built in. Nothing to install.
- Administrator rights for Services, scheduled tasks, machine-wide settings, some Harden checks and restore points. Scan works without them, with fewer details.

## FAQ

**Is it safe?**
Checking changes nothing. Only the changes you tick and confirm are made, they use settings Windows itself exposes, and every one is recorded so **Undo all changes** (under Advanced) or `RamAltman.cmd -Undo` puts it back. You can read the whole script before running it.

**Does it send any data?**
No. It makes no network connections and has no telemetry. Logs stay on your PC.

**Why is there no "free up RAM" button?**
Because it does not help. Free RAM that Windows is not using for cache is wasted. Forcing it free makes the next few minutes slower, not faster. If your RAM really is under pressure, the fix is fewer things running, which is what RamAltman helps with.

**Why does the window itself use 200 MB or more?**
That is the cost of the Windows display framework that draws it. Every check runs in a separate short-lived process, so the heavy Windows modules a check loads are handed back as soon as it finishes. Close RamAltman when you are done; it does not need to stay open.

**Something broke after applying. What now?**
Open RamAltman, go to Advanced and choose **Undo all changes** (or run `RamAltman.cmd -Undo`), then restart the PC. If you still have a problem, use the System Restore point if one was created, and please report what happened along with the output of `-Scan`.

## For developers

- `RamAltman.ps1 -Selftest` (and, elevated, `RamAltman.cmd -Selftest`) checks apply and undo on scratch registry keys, services and tasks, and that a scan writes nothing.
- `powershell -STA -File tools\Invoke-GuiSmoke.ps1` opens the real window, screenshots every step (with all writes stubbed), then applies and undoes one scratch registry value through the window to prove the round trip. See `docs/ARCHITECTURE.md` for how the window and the engine fit together, and `DESIGN.md` for the visual system.
