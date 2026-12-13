---
version: 1
slug: "ramaltman-ps1"
primary_target: "RamAltman.ps1"
related_targets: []
---

Scope: RamAltman desktop window (WPF hosted by Windows PowerShell 5.1), embedded in RamAltman.ps1 and launched by RamAltman.cmd.
Mode: Operate.
Audience: non-technical Windows home users whose PC feels slow (primary); power users one click away via Advanced.
Job: learn whether RAM is really the problem, apply only safe reversible changes, undo anything.
Proof: the live scan of this PC (verdict, biggest apps, pending changes); no invented numbers.
Constraints: ASCII-only XAML, no network, no new dependencies, every engine gate (managed PC, needs admin, different account) visible and enforced; Diskman sibling world with RamAltman's own accent.
Open decisions: none.

## Direction contract

THESIS: A guided check-up, not a control panel: Check, Review, Done. It refuses the optimizer-category default of a giant "Boost" button and a wall of toggles, and leads with an honest verdict that may say nothing needs doing.

OWN-WORLD: Diskman's dark family (ground #141416, cards #1E1E22, panel #1C1C20, borders #333338, text #EDEDED / #A1A1AA, Segoe UI, 5-6px radii, styled grids, log console, status bar) with RamAltman's own violet accent (#8B7CF6 text/marks, #5B4BD6 primary fill) so the siblings are distinguishable. Teal = healthy, amber = attention, red = destructive, never decorative.

STORY: The user sees one sentence about their RAM and why, the apps holding the most memory, and a count of safe changes. They review those changes with what each costs, apply them, see each result, and know Undo is one button away.

FIRST VIEWPORT: Brand left, three-step stepper top right. Full-width live RAM strip (usable, in use, available, commit bar, health word). Then a 22px verdict sentence with a one-line reason, a two-column body (biggest apps grid left, "what we found" list right), and the primary "Review N safe changes" button bottom right with "Advanced options" beside it.

FORM: Guided three-step check-up with an Advanced drawer; dealt lead, position 5 of 7; seed: 12afb031643edc3e.

FINISH: "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"

Signature interaction: the RAM strip refreshes live every 2 s, and the step change slides the next step in (180 ms ease-out); Done stamps each change done / skipped / failed.
