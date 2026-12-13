# RamAltman design

## Intent

Ordinary Windows users with "high RAM" complaints are poorly served by the usual tools. Many "optimizers" make changes that are unsafe, irreversible or actively harmful, and report misleading numbers to look effective. RamAltman aims to do the opposite: a small set of well-understood changes, honest measurement, and a reliable way back. Trust and reliability are the product; performance gains are a side effect.

## Goals

- Reduce background load (startup apps, telemetry, unneeded background activity) on Windows 10 and 11.
- Report memory pressure honestly, including "your RAM is fine" when it is.
- Make every change reversible to the exact prior state, including "this value did not exist".
- Read-only by default; changes only with explicit confirmation.
- Be auditable: one script a user can read before running.

## Non-goals

- Maximum performance at any cost.
- Covering every possible tweak. A short vetted list beats a long risky one.
- Managing third-party software, drivers or hardware settings.
- A GUI.

## Anti-goals (things we actively refuse)

- **Standby list flushing and working set trimming.** These discard cache Windows built on purpose. Memory counters improve briefly, then the system re-reads from disk and feels slower.
- **Disabling SysMain/Superfetch, memory compression or the pagefile.** These features help most on low-RAM machines, the very users we target.
- **Touching Defender or Windows Update.** Security must never be traded for a metric.
- **Registry folklore** such as `LargeSystemCache`, with no measurable benefit on modern desktops.
- **Setting services to Disabled**, or disabling "all non-Microsoft services".
- **Killing processes, deleting files, editing third-party apps.**
- **Network access or telemetry** of any kind.

## Architecture

- `RamAltman.cmd`: launcher. Self-elevates via UAC and starts `powershell.exe -ExecutionPolicy Bypass -File RamAltman.ps1` with the user's arguments. Execution policy is bypassed for that process only.
- `RamAltman.ps1`: everything else, in one file, Windows PowerShell 5.1, no modules.
  - Mode dispatch: `-Scan` (default), `-Apply [-Yes] [-Only ids]`, `-Undo`, `-Selftest`.
  - Measurement: reads performance counters and CIM data; groups processes by app.
  - Tweak catalog: a data table (below); the engine iterates it rather than having per-tweak code paths.
  - Undo log: `%LOCALAPPDATA%\RamAltman\undo-log.json`.

## Tweak catalog schema

Each tweak is one entry:

| Field | Meaning |
|---|---|
| `Id` | Stable short identifier, used by `-Only` and the undo log. |
| `Category` | Startup, Services, Telemetry (scheduled tasks), Background, Browser, or report-only Harden/Advice. |
| `Risk` | Low or Med. Nothing higher is admitted to the catalog. |
| `NeedsAdmin` | Whether elevation is required; skipped with a clear message if not elevated. |
| `Get` | Reads the current state. Must have no side effects. |
| `Set` | Applies the desired state. |
| `Revert` | Restores a recorded prior state, including removing a value that did not exist before. |

Advice entries have only `Get`; they never write. Harden entries are report-only in v1; opt-in fixes are future work.

## Safety model

1. **Read-only default.** `-Scan` calls only `Get`. This is enforced by test, not by convention.
2. **Preview and per-category consent.** `-Apply` shows exactly what will change and asks per category unless `-Yes` is given.
3. **Record before write.** Before each `Set`, the prior state from `Get` is appended to the undo log and flushed to disk. If recording fails, the write does not happen.
4. **Undo is the primary safety net.** `-Undo` replays the log in reverse order through `Revert`.
5. **System Restore is secondary.** A restore point is attempted before applying. It requires admin and System Restore enabled, and Windows throttles creation to one per 24 hours. The tool verifies whether a new point exists and reports the truth; it never claims one was created when it was not.
6. **Narrow mechanisms.** Services go only to Manual, only from a vetted allowlist. Startup items are disabled through `Explorer\StartupApproved` keys, the same mechanism as Task Manager, so nothing is deleted and the user can re-enable them there too.

## Measurement

"% RAM used" is not a problem metric: Windows deliberately uses spare RAM as cache. Scan reports instead:

- Commit charge versus commit limit.
- Available memory, separating out reclaimable standby cache.
- Hard page faults per second (real disk paging).
- Top consumers grouped by app (all of a browser's processes summed), and startup items with their memory cost.

Gains are measured after a reboot, using commit charge, idle process count and startup item count, and printed as a before/after report. We do not promise MB savings; results depend on what was running.

Reference baseline (author's PC): 24 GB installed, 59% used, about 9.5 GB of that reclaimable standby cache, so no real pressure. Brave had 22 processes using 4.7 GB. The correct output is "your RAM is fine", with browser Memory Saver as the main advice. A tool that cannot say this is not honest.

## Testing strategy

`-Selftest` runs on the user's own machine, because behavior differs across Windows builds:

- For each registry tweak, redirect it to a scratch key `HKCU:\Software\RamAltmanTest`, record the original state, apply, undo, and assert the state matches the original exactly, including the "value did not exist" case.
- Run a full Scan and assert it performed zero writes.
- Remove the scratch key and report pass/fail per tweak.

Services, scheduled tasks and restore points are not exercised by Selftest, since they cannot be safely sandboxed; their `Get`/`Revert` paths are kept small and reviewed by hand.

## Approaches considered

- **Single PowerShell script (chosen).** Built into every Windows 10/11 machine, no install, and the user can read the exact code that will run. Auditability is the main trust feature.
- **GUI application.** Friendlier, but larger, harder to review, and needs a framework or runtime. Not worth the loss of transparency.
- **Compiled executable.** Easiest to distribute, but opaque: users must trust a binary, and unsigned executables trigger SmartScreen warnings, which is the wrong first impression for a trust-first tool.

## Future work

- Code signing for the script, so it can run without Bypass.
- More catalog entries, each with a stated reason and a revert path, only after review.
- Optional export of the before/after report to a text file for sharing on help forums.
- Localization of report text.
