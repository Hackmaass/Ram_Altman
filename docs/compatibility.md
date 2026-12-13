# Compatibility

**Testing status, stated plainly:** the tool has been tested on exactly ONE machine: Windows 11 Home, 24 GB RAM, run from a non-admin (standard) session. Everything else in this document is what the tool is **designed for** and is **UNTESTED** until it appears in the "Tested" column with a date. Do not quote anything here as tested in marketing or support replies unless that column says so.

Legend: **Tested** = verified on real hardware or a VM, with date. **Designed for** = the code intends this behaviour; not yet verified. **No** = not supported.

## Supported platforms

| Item | Status | Tested |
|---|---|---|
| Windows 11 Home, 64-bit | Supported | Yes: one PC, 24 GB, standard-user session [PLACEHOLDER: date, build] |
| Windows 11 Pro, 64-bit | Designed for | UNTESTED |
| Windows 10 22H2 Home, 64-bit | Designed for | UNTESTED |
| Windows 10 22H2 Pro, 64-bit | Designed for | UNTESTED |
| Windows 10 older than 22H2 | No (out of Microsoft support) | n/a |
| 32-bit Windows | No | n/a |
| Windows on ARM | Not stated as supported | UNTESTED |
| Windows Server (any) | No: refused | UNTESTED |
| Windows PowerShell 5.1 (built in) | Required | Yes (on the one tested PC) |
| PowerShell 7 (pwsh) | Not required; launcher uses built-in 5.1 | UNTESTED |
| RAM size: any | Designed for | Only 24 GB tested |
| Laptops and desktops | Designed for | Only one PC tested (Windows 11 Home); laptop/desktop type not recorded |
| Any display language / locale | Designed for: counters read via language-independent WMI/CIM, not localised counter names | UNTESTED (only one locale tested [PLACEHOLDER: which]) |

## Behaviour matrix

| Situation | Designed behaviour | Tested |
|---|---|---|
| Standard user (not elevated) | Scan runs with fewer details. Admin-only tweaks (services, scheduled tasks, machine-wide settings, restore point) are skipped, each with a message saying why. | Yes: this is the one tested session |
| Administrator (elevated via UAC) | All catalog tweaks available, each still asks for confirmation per category. | UNTESTED |
| Domain-joined or MDM-managed PC | Detected; tool runs report-only and applies nothing, with a message to ask IT. | UNTESTED |
| Windows Server | Refused at start with a message. | UNTESTED |
| PowerShell Constrained Language Mode (e.g. AppLocker/WDAC policy) | Refused at start with a message explaining why. | UNTESTED |
| 32-bit PowerShell on 64-bit Windows | Relaunches itself in 64-bit PowerShell so registry and service reads hit the right locations. | UNTESTED |
| Elevated as a different account (e.g. parent types their admin password on a child's PC) | Only machine-wide changes are applied. Per-user changes and Store app removal are blocked, because they would land on the admin's profile instead of the signed-in user's. An explanation is shown. | UNTESTED |
| Windows 10 vs Windows 11 | Windows 11-only tweaks (for example Widgets, Copilot, Chat button) are skipped on Windows 10 with a message. | Windows 11 only |
| A Windows build that blocks a setting | The tool checks the value after writing; if Windows refused it, the tool rolls it back from the undo log and reports it. | UNTESTED [PLACEHOLDER: confirm once observed] |
| System Restore off, or a restore point already made in the last 24 hours | Tool reports that no new restore point was created; undo log is still used. | UNTESTED |
| Corrupted or unavailable WMI/CIM | Scan should report the failure plainly rather than crash or apply anything. | UNTESTED |

## Before claiming wider support

Move a row to "Tested" only after running `-Scan`, `-Apply` on a chosen set, a reboot, `-Undo`, and `-Selftest` on that configuration, and recording the date, Windows build and edition. Useful configurations to test: Windows 10 22H2 Home with 4 GB, Windows 11 Home and Pro, a non-English locale, a standard user elevating with a different admin account, a domain-joined PC, and a PC with a damaged WMI repository. Windows 11 Home has no Hyper-V or Sandbox, so use VirtualBox or VMware.
