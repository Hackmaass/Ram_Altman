# RamAltman

**An honest memory check-up for Windows.** RamAltman tells you whether your RAM is really under pressure, shows what is actually using it, and offers a short list of safe, reversible changes: startup apps, background telemetry, nags and ads. Nothing changes until you review the list and say yes, and every change can be undone.

No "RAM cleaner" tricks. No installer, no dependencies, no telemetry. One readable PowerShell script.

![The RamAltman check-up: RAM verdict, apps using the most memory, and what it found](docs/img/check.png)

## Run it

### One line in PowerShell (quickest)

Open **PowerShell** (Start menu, type `powershell`, press Enter) and paste:

```powershell
irm https://raw.githubusercontent.com/Hackmaass/Ram_Altman/main/install.ps1 | iex
```

This downloads `RamAltman.ps1` to `%LOCALAPPDATA%\RamAltman\app` and opens the RamAltman window. Windows asks for administrator rights; say **Yes** for all changes to be available, or **No** to run with fewer. Run the same line again any time to get the latest version.

Prefer to read before you run? Open [`install.ps1`](install.ps1) first: it is about 30 lines, and it is the only part of RamAltman that touches the network.

### Download and double-click

1. Click **Code > Download ZIP** on this page and extract it to a folder.
2. Optional but encouraged: open `RamAltman.ps1` in Notepad and read it. It is meant to be read.
3. Double-click `RamAltman.cmd`. If Windows SmartScreen warns about a downloaded file, choose **More info > Run anyway**.

Both ways run the script with `-ExecutionPolicy Bypass` for that one process only. Your system's execution policy is not changed.

## How it works

RamAltman is a guided check-up in three steps.

1. **Check.** A read-only look at your PC: is memory really short, which apps use the most, and what could be better. If it says your RAM is fine, it probably is.
2. **Review.** Every suggested change in plain words, with what you lose and a risk level. Only Low-risk changes are ticked for you; untick anything you want to keep.
3. **Done.** Exactly what happened to each change: applied, already set, skipped or not changed. **Undo all changes** is right there.

![Review: each change with what you lose, its risk and its status](docs/img/review.png)

**Advanced options** holds the extras: your startup apps one by one, removal of preinstalled apps you may not use (such as News, Solitaire or Clipchamp), read-only security checks, the change history and saved reports.

## What it changes

| Area | Examples | Notes |
|---|---|---|
| **Startup apps** | Updaters, printer monitors, chat apps that start with Windows | Same switch as Task Manager's Startup tab. Each app shows the memory it holds. Nothing is deleted. |
| **Services** | Windows usage-data (telemetry), Offline Maps updater, crash reporting | Set to start only when needed (Manual), never Disabled. |
| **Scheduled tasks** | Telemetry, compatibility appraiser, feedback requests | Turned off, not deleted. |
| **Background, ads and nags** | Game DVR, Store apps in the background, Widgets, Start menu ads, advertising ID, Bing results in Start search | Each one is reversible. |
| **Edge** | Startup boost, running in the background after you close it | Edge may then say "managed by your organization"; undo removes that. |
| **Advice only** | Turn on Memory Saver in Brave, Chrome or Edge | RamAltman changes nothing here; it tells you where the setting is. |
| **Security checks** | Defender, firewall, SMB1, UAC, Remote Desktop, BitLocker, Secure Boot | Report only. It tells you what is off and where to fix it. |

## What it refuses to do, and why

- **Flush the standby list or trim working sets ("RAM cleaners").** That throws away cache Windows built on purpose. The numbers look better for a moment, then everything has to be read back from disk and the PC gets slower.
- **Disable SysMain (Superfetch), memory compression or the pagefile.** These help low-RAM machines. Turning them off usually makes things worse and can cause crashes.
- **Touch Defender or Windows Update.** Your security should not get weaker so a number looks better.
- **Apply registry folklore** such as `LargeSystemCache`: old advice for old Windows versions.
- **Disable "all non-Microsoft services".** Too blunt; it breaks drivers, VPNs and backup tools.
- **Kill processes, delete your files or change third-party apps.** Ever.

## How it reads memory

Windows deliberately fills spare RAM with cache, because unused RAM is wasted RAM. So "% used" in Task Manager is not a warning sign. RamAltman looks at commit charge (how much memory apps have reserved), truly available memory and hard page faults, which show real pressure.

Example from the author's PC: 24 GB installed and 59% "used", but about 9.5 GB of that was cache Windows can hand back instantly. Brave was running 22 processes using 4.7 GB. Verdict: no real memory pressure. The most useful advice was about browser tabs, not system settings.

## Undo

Before every change, RamAltman records the old value (or that there was none) in `%LOCALAPPDATA%\RamAltman\undo-log.json`. **Undo all changes**, in the window or as `RamAltman.cmd -Undo`, puts every value back exactly. After a full undo the log is kept, renamed with the date.

As a second safety net it tries to create a System Restore point before applying. That needs administrator rights and System Restore turned on, and Windows allows one per 24 hours; RamAltman tells you plainly whether one was created. Removed preinstalled apps are the one thing Undo cannot bring back: reinstall them from the Microsoft Store.

## When it holds back

- **Work or school PCs** (domain-joined, Azure AD-joined or managed by Intune/MDM): report only, so it does not fight your IT department.
- **Elevated as a different account** (for example a parent typing their password on a child's PC): per-user changes and app removal are blocked, because they would land on the wrong account.
- **Not administrator:** system-wide changes are shown but locked, with a **Restart as administrator** button.
- **Windows 10:** Windows 11-only changes (Widgets, Chat button) are left out.
- **Windows Server and restricted PowerShell:** RamAltman will not run.

## Command line

Everything in the window also works from a console. Run these from the RamAltman folder (or `%LOCALAPPDATA%\RamAltman\app` after the one-line install).

| Command | What it does | Changes anything? |
|---|---|---|
| `RamAltman.cmd` | Opens the window (asks for administrator rights). | Only what you confirm |
| `RamAltman.cmd -Menu` | The same features as a text menu. Also the fallback if the window cannot open. | Only what you confirm |
| `RamAltman.ps1 -Scan` | Read-only report: memory pressure, top apps, startup items, possible changes, security checks. | No |
| `RamAltman.ps1 -Report` | The same report, saved to `%LOCALAPPDATA%\RamAltman\reports`. | No |
| `RamAltman.ps1 -Support` | The report plus your undo log, for asking for help. Saved locally; nothing is uploaded. | No |
| `RamAltman.ps1 -Apply` | Preview, confirm per category, then apply. | Yes, after you confirm |
| `RamAltman.ps1 -Apply -Yes` | No prompts; Low-risk changes only. | Yes |
| `RamAltman.ps1 -Apply -Only id1,id2` | Only the listed change ids (shown by `-Scan`). | Yes |
| `RamAltman.ps1 -Undo` | Restores everything in the undo log. | Yes, back to before |
| `RamAltman.ps1 -Selftest` | Proves apply and undo on scratch keys and that a check writes nothing. | Only scratch items, removed afterwards |

To run the `.ps1` directly: `powershell -ExecutionPolicy Bypass -File RamAltman.ps1 -Scan`.

After applying, restart and run `-Scan` again: it compares commit charge, background processes and startup items with the moment before your first change.

## Requirements

- Windows 10 or Windows 11.
- Windows PowerShell 5.1, which is built in. Nothing to install.
- Administrator rights for services, scheduled tasks, machine-wide settings, some security checks and restore points. Everything else works without them.

## FAQ

**Is it safe?**
Checking changes nothing. Only the changes you tick and confirm are made, they use settings Windows itself exposes, and each one is recorded so Undo can put it back. You can read the whole script before running it.

**Does it send any data?**
No. RamAltman makes no network connections and has no telemetry. Reports and logs stay on your PC. The only download is the one-line installer fetching the script from this repository.

**Why is there no "free up RAM" button?**
Because it does not help. Free RAM that Windows is not using for cache is wasted, and forcing it free makes the next few minutes slower. If your RAM really is under pressure, the fix is fewer things running, which is what RamAltman helps with.

**Why does the window itself use 200 MB or more?**
That is the Windows display framework that draws it. Each check runs in a separate short-lived process and hands its memory back when it finishes. Close RamAltman when you are done; it does not need to stay open.

**Something broke after applying. What now?**
Open RamAltman, go to **Advanced options** and choose **Undo all changes** (or run `RamAltman.cmd -Undo`), then restart. If a problem remains, use the System Restore point if one was created, and please open an issue with the output of `-Scan`.

**How do I remove RamAltman?**
Undo your changes first if you want them back, then delete the RamAltman folder (and `%LOCALAPPDATA%\RamAltman`, which holds the undo log, reports and the one-line install's copy).

## For developers

- `RamAltman.ps1 -Selftest` checks apply and undo on scratch registry keys and that a check writes nothing. Run it elevated (`RamAltman.cmd -Selftest`) to also cover services, scheduled tasks and machine-wide keys.
- `powershell -STA -File tools\Invoke-GuiSmoke.ps1` opens the real window from a stubbed copy, screenshots every step and state, then applies and undoes one scratch registry value through the window to prove the round trip.
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) explains how the window, the worker process and the engine fit together. [`DESIGN.md`](DESIGN.md) describes the visual system.
