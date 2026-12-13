# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

<!-- Not a web app: a native Windows desktop window (WPF/XAML) hosted by Windows PowerShell 5.1. "web" is the closest schema value; there is no browser, no web stack and no network access. -->

## Stack

Windows PowerShell 5.1 + WPF (XAML embedded as an ASCII here-string in `RamAltman.ps1`). Zero dependencies, no installer, no build step. Same stack as the author's sibling tool Diskman (`D:\Projects\Diskman`).

## Users

Primary (confirmed): non-technical Windows home users whose PC feels slow or "out of memory", often on older or low-RAM hardware, running Windows 10 or 11. They want to know whether something is wrong and fix it safely without understanding services, scheduled tasks or registry keys.

Secondary: power users who want per-tweak control; served one step away from the first screen, never at the expense of the primary user.

## Product Purpose

Tell the user the truth about their RAM (is there real pressure, and what is causing it), then make Windows leaner by turning off unnecessary background features, startup apps and telemetry, with every change reversible. Success: the user understands their situation in one glance, applies only safe changes, and can undo everything.

## Positioning

Honest diagnosis instead of a "RAM cleaner". It refuses snake-oil tricks (standby flushing, working-set trimming, disabling the pagefile or SysMain), says "your RAM is fine" when it is, shows what each change costs ("you lose"), records every change in an undo log before writing it, and runs report-only on managed PCs. The whole tool is one readable script.

## Operating Context

Run occasionally, when the PC feels slow, often with a game, browser or IDE open. Launched by double-clicking `RamAltman.cmd`, which asks for admin rights and falls back to standard-user mode. A console menu and CLI modes (`-Scan`, `-Apply`, `-Undo`, `-Report`, `-Support`, `-Selftest`) remain for power users and scripting.

## Capabilities and Constraints

- Read-only report: RAM health verdict (commit charge, available memory, hard faults), biggest apps grouped by name, startup items, diagnosis (usable vs installed RAM, nonpaged pool, pagefile risk, long-running memory holders), security checks.
- About 38 reversible tweaks (startup apps, services to Manual, telemetry tasks, background/ads settings, Edge policies), each with Low/Medium risk, a "you lose" line and a blocked reason when it cannot run.
- Preinstalled app removal (per user; not covered by Undo; reinstall from the Microsoft Store).
- Never kills processes, never deletes files, no network, no telemetry.
- Gates: managed PC = report-only; elevated as a different account = per-user changes blocked; needs admin = skipped.
- Undo log at `%LOCALAPPDATA%\RamAltman\undo-log.json`; reports saved under `%LOCALAPPDATA%\RamAltman\reports`.
- Open source. No licence file chosen yet.

## Brand Commitments

Name: RamAltman (working name). Visually a sibling of Diskman by the same author: same dark family, type and controls, with its own accent so the two tools are distinguishable (confirmed). Voice: calm, plain, honest; no hype, no MB or speed promises.

## Evidence on Hand

Real scan output from the author's PC (Windows 11 Home, 24 GB). No testimonials, benchmarks or user counts exist; do not invent any.

## Product Principles

1. Diagnose before acting: lead with the verdict and the reason.
2. Every change shows its cost and can be undone.
3. Safe by default: only Low-risk changes are pre-selected; Medium risk is opt-in.
4. Say when nothing needs doing.
5. Simple first, control one step away.

## Accessibility & Inclusion

Keyboard navigable with visible focus; screen-reader names on grids and controls; text contrast at least WCAG AA on the dark theme (Diskman ships a contrast checker at `tools\Measure-Contrast.ps1`).
