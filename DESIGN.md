---
name: RamAltman
description: An honest memory check-up for Windows, in three steps - Check, Review, Done.
colors:
  ground: "#141416"
  surface: "#16161A"
  panel: "#1C1C20"
  card: "#1E1E22"
  input-bg: "#202026"
  console-bg: "#0D0D0F"
  control: "#2A2A30"
  control-hover: "#383842"
  track: "#26262C"
  row-alt: "#1A1A1E"
  row-hover: "#24242B"
  row-selected: "#2A2550"
  border: "#333338"
  border-mid: "#3F3F46"
  border-control: "#5A5A64"
  text: "#EDEDED"
  text-body: "#D4D4D8"
  text-dim: "#A1A1AA"
  text-ahead: "#8A8A93"
  violet: "#8B7CF6"
  violet-fill: "#5B4BD6"
  violet-fill-hover: "#6D5DE8"
  violet-fill-pressed: "#4536B0"
  violet-light: "#B9AEFF"
  violet-tint: "#221E3D"
  violet-tint-text: "#C9C1FF"
  teal: "#2EC4B6"
  teal-text: "#5EE0D3"
  teal-tint: "#12302D"
  teal-edge: "#1F5F59"
  amber: "#FFB703"
  amber-text: "#FFD166"
  amber-tint: "#33290E"
  banner-bg: "#221E12"
  banner-edge: "#6B5418"
  banner-text: "#F1E3BE"
  red: "#E63946"
  red-text: "#FF8A93"
  danger-fill: "#9D0208"
  danger-fill-hover: "#C1121F"
  log-text: "#7FD8CF"
typography:
  display:
    fontFamily: "Segoe UI, sans-serif"
    fontSize: "24px"
    fontWeight: 600
  headline:
    fontFamily: "Segoe UI, sans-serif"
    fontSize: "20px"
    fontWeight: 600
  brand:
    fontFamily: "Segoe UI, sans-serif"
    fontSize: "20px"
    fontWeight: 700
  metric:
    fontFamily: "Segoe UI, sans-serif"
    fontSize: "16px"
    fontWeight: 700
  title:
    fontFamily: "Segoe UI, sans-serif"
    fontSize: "14px"
    fontWeight: 600
  body:
    fontFamily: "Segoe UI, sans-serif"
    fontSize: "13px"
    fontWeight: 400
  body-sm:
    fontFamily: "Segoe UI, sans-serif"
    fontSize: "12px"
    fontWeight: 400
  label:
    fontFamily: "Segoe UI, sans-serif"
    fontSize: "11px"
    fontWeight: 400
  mono:
    fontFamily: "Consolas, monospace"
    fontSize: "11px"
    fontWeight: 400
    lineHeight: "15px"
rounded:
  bar: "2px"
  sm: "4px"
  control: "5px"
  panel: "6px"
  pill: "9px"
  chip: "14px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
components:
  button:
    backgroundColor: "{colors.control}"
    textColor: "{colors.text}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.control}"
    padding: "7px 14px"
  button-hover:
    backgroundColor: "{colors.control-hover}"
  button-pressed:
    backgroundColor: "{colors.panel}"
  button-primary:
    backgroundColor: "{colors.violet-fill}"
    textColor: "#FFFFFF"
    typography: "{typography.body}"
    rounded: "{rounded.control}"
    padding: "9px 18px"
  button-primary-hover:
    backgroundColor: "{colors.violet-fill-hover}"
  button-primary-pressed:
    backgroundColor: "{colors.violet-fill-pressed}"
  button-danger:
    backgroundColor: "{colors.danger-fill}"
    textColor: "#FFFFFF"
    rounded: "{rounded.control}"
    padding: "7px 14px"
  button-danger-hover:
    backgroundColor: "{colors.danger-fill-hover}"
  button-link:
    textColor: "{colors.violet}"
    typography: "{typography.body}"
    rounded: "{rounded.sm}"
    padding: "6px 8px"
  checkbox:
    backgroundColor: "{colors.input-bg}"
    rounded: "{rounded.sm}"
    size: "18px"
  checkbox-checked:
    backgroundColor: "{colors.violet-fill}"
  step-chip-current:
    backgroundColor: "{colors.violet-tint}"
    textColor: "{colors.violet-tint-text}"
    rounded: "{rounded.chip}"
    padding: "4px 12px"
  step-chip-done:
    backgroundColor: "{colors.teal-tint}"
    textColor: "{colors.teal-text}"
    rounded: "{rounded.chip}"
    padding: "4px 12px"
  step-chip-ahead:
    backgroundColor: "{colors.panel}"
    textColor: "{colors.text-ahead}"
    rounded: "{rounded.chip}"
    padding: "4px 12px"
  risk-pill-low:
    backgroundColor: "{colors.teal-tint}"
    textColor: "{colors.teal-text}"
    rounded: "{rounded.pill}"
    padding: "2px 8px"
  risk-pill-medium:
    backgroundColor: "{colors.amber-tint}"
    textColor: "{colors.amber-text}"
    rounded: "{rounded.pill}"
    padding: "2px 8px"
  ram-strip:
    backgroundColor: "{colors.panel}"
    rounded: "{rounded.panel}"
    padding: "11px 16px"
  findings-card:
    backgroundColor: "{colors.card}"
    rounded: "{rounded.panel}"
    padding: "8px 14px"
  gate-banner:
    backgroundColor: "{colors.banner-bg}"
    textColor: "{colors.banner-text}"
    rounded: "{rounded.panel}"
    padding: "8px 14px"
  data-grid:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.text}"
    typography: "{typography.body-sm}"
    height: "34px"
  activity-log:
    backgroundColor: "{colors.console-bg}"
    textColor: "{colors.log-text}"
    typography: "{typography.mono}"
    rounded: "{rounded.panel}"
    padding: "5px 4px 5px 10px"
    height: "68px"
  tab:
    backgroundColor: "{colors.panel}"
    textColor: "{colors.text-dim}"
    typography: "{typography.body}"
    padding: "8px 16px"
  tab-selected:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.violet}"
---

# Design System: RamAltman

## Overview
**Creative North Star: "The Guided Check-up"**

RamAltman is a calm examination, not a control panel. The window walks one person through Check, Review and Done, and every screen leads with a plain sentence about their PC before any control appears. It is a native WPF window in Windows PowerShell 5.1: dark, dense, quiet, and a visible sibling of Diskman, sharing its ground, cards, borders, Segoe UI type, styled grids, log console and status bar, and set apart by its own violet.

The system is built on restraint. Violet carries the identity and every forward action; teal, amber and red appear only when they mean healthy, attention or destructive. Depth comes from near-black tonal steps, never shadows. Motion is short and functional: a step slides in, results stamp in one by one, and the RAM strip updates every two seconds.

Confirmed rejections: the optimizer default of a giant "Boost" button, a wall of toggles as the first screen, health scores in place of a sentence, and anything that looks like a "RAM cleaner".

**Key Characteristics:**
- One verdict sentence (24px) with a one-line reason, above everything else on Check.
- Three-step stepper chips; Advanced is a drawer of tabs one link away, never the first screen.
- A live RAM strip that is the only always-visible numeric surface.
- Tonal layering on a #141416 ground; flat, borders 1px, no shadows.
- Every step page (Check, Review, Done) ends with a single bottom-right primary button.

## Colors
A near-black neutral ladder with one violet identity and three semantic hues that are never decorative.

### Primary
- **Altman Violet** (#8B7CF6): the identity color. Brand wordmark, link buttons, commit bar, scan bar, selected tab, hover border on default buttons, the commit percentage.
- **Violet Fill** (#5B4BD6): the primary button fill and the checked checkbox. Hover #6D5DE8, pressed #4536B0.
- **Violet Light** (#B9AEFF): the focus ring, primary hover border and checkbox hover border.
- **Violet Tint** (#221E3D with #C9C1FF text): the current step chip only.
- **Row Selected** (#2A2550): the selected grid row.

### Secondary (semantic)
- **Healthy Teal** (#2EC4B6): healthy word, done result mark, Low-risk pill border, passed security check. Text form #5EE0D3, tint #12302D, edge #1F5F59 for finished steps.
- **Attention Amber** (#FFB703): "Under pressure", commit bar at 85% and above, Medium-risk pill border, skipped mark, warnings. Text form #FFD166, tint #33290E. The gate banner uses its own amber-brown set (#221E12 ground, #6B5418 edge, #F1E3BE text).
- **Destructive Red** (#E63946): failed mark and the danger button border. Text form #FF8A93; danger fill #9D0208, hover #C1121F.

### Neutral
- **Ground** (#141416): the window background.
- **Surface** (#16161A), **Panel** (#1C1C20), **Card** (#1E1E22), **Input** (#202026): the tonal ladder, in that order.
- **Console** (#0D0D0F): the activity log, the only surface below the ground; its text is #7FD8CF.
- **Control** (#2A2A30, hover #383842) and **Track** (#26262C): button fill and bar tracks.
- **Border** (#333338), **Border Mid** (#3F3F46, button borders), **Border Control** (#5A5A64, checkbox edge and stepper chevrons).
- **Text** (#EDEDED), **Text Body** (#D4D4D8), **Text Dim** (#A1A1AA), **Text Ahead** (#8A8A93, upcoming step chips only).

### Named Rules
**The Meaning-Only Color Rule.** Teal means healthy or done, amber means attention or opt-in risk, red means destructive or failed. None of them is ever used for decoration, and violet is never used to signal health.

**The Sibling Accent Rule.** Everything Diskman shares stays Diskman's value; only the accent changes, to violet (#8B7CF6 marks, #5B4BD6 fills), so the two tools are told apart at a glance.

## Typography
**Body and Display Font:** Segoe UI (the Windows system face), at 13px for the window. **Mono:** Consolas, only in the activity log. One family carries every level; hierarchy comes from size and weight, never a second face.

### Hierarchy
- **Display** (SemiBold, 24px): the verdict sentence and the Review and Done titles. The direction contract asked for 22px; the build ships 24px and this records the build.
- **Headline** (SemiBold, 20px): the Advanced options title.
- **Brand** (Bold, 20px, violet): the RamAltman wordmark, followed by a 13px dim "| Memory check-up".
- **Metric** (Bold, 16px): the three strip values; the health word sits at 17px Bold in its semantic color.
- **Title** (SemiBold, 14px, 8px below): section heads such as "Apps using the most memory" and "What we found".
- **Body** (Regular, 13px): sub-verdict lines (dim, max width 760px), finding titles (SemiBold), tab headers, primary and link buttons.
- **Body Small** (12px): grids, finding details (dim), default buttons (SemiBold), notes beside the action row, banner text.
- **Label** (11px, dim): strip labels, commit caption, risk pills (SemiBold), status bar.
- **Mono** (Consolas 11px, 15px line height): activity log lines, prefixed HH:mm:ss.

Numeric grid columns are right-aligned with tabular numerals.

## Layout
- Window 1100 x 760, minimum 920 x 640, centered; it never opens larger than the work area, and the minimum shrinks (to no less than 760 x 480) on small screens.
- Outer margin 16px left and right, 14px top, 10px bottom. Rows, top to bottom: brand and stepper, RAM strip, gate banner (collapsed unless a gate applies), the page, the activity log (fixed 68px), the status bar.
- Vertical rhythm between bands: 12px under the header, 10px above the banner, 16px above the page, 12px above the log, 8px above the status bar.
- RAM strip columns: three 130px metric columns, a flexible commit column, and a 170px right-aligned health column.
- Check page: verdict block (18px below), then a two-column body (flexible apps grid, 24px gutter, 380px findings card), then the action row 14px below.
- Every page's action row: secondary or note on the left, primary on the far right; Review and Done put Back or Undo far left.
- Density is compact: 34px minimum grid rows, 10 x 7px cell padding, 8px vertical spacing between findings.

**The One Primary Rule.** Each step page (Check, Review, Done) has exactly one primary (violet-fill) button, bottom right, and its label states the count it will act on ("Review 5 changes", "Apply 4 changes").

## Elevation & Depth
No shadows anywhere. Depth is tonal: the console (#0D0D0F) sits below the ground (#141416), and surface, panel, card and input step upward from it, each separated by a 1px #333338 border. Hover lifts by lightening a fill (#2A2A30 to #383842, row #24242B), never by an offset or glow.

**The Flat Ladder Rule.** A new surface takes the next tonal step and a 1px border; it never gets a drop shadow.

## Shapes
Small, consistent radii: 2px for the thin busy bars, 4px for checkboxes, progress bars, link hovers and scroll thumbs, 5px for buttons, 6px for the strip, cards, banner, log and tab tops (6,6,0,0). Only two rounded shapes exist: the 9px risk pill and the 14px stepper chip. Borders are 1px (1.5px on the checkbox). Scrollbars are 12px, transparent track, a #4A4A52 thumb with 2px inset that turns #6B6B75 on hover and violet while dragging.

## Components

### Buttons
Quiet, solid, and labeled with what they do.
- **Default:** #2A2A30 fill, 1px #3F3F46 border, 5px radius, 7 x 14px padding, 12px SemiBold. Hover #383842 with a violet border; pressed #1C1C20; disabled at 0.4 opacity.
- **Primary:** #5B4BD6 fill, #8B7CF6 border, white 13px Bold, 9 x 18px padding. Hover #6D5DE8 with #B9AEFF border; pressed #4536B0.
- **Danger:** #9D0208 fill, #E63946 border, white text; hover #C1121F. Only for "Remove ticked apps", which Undo cannot reverse.
- **Link:** transparent, violet 13px SemiBold, 6 x 8px padding, #25252C hover wash. For "Advanced options" and "Back to check-up".
- **Focus:** a 2px #B9AEFF ring, 2px outside the control, 6px radius, on every button, checkbox and tab.
- **Busy:** while a job runs, every action button is disabled and restored to its prior state afterwards.

### Checkbox
18px square, 4px radius, #202026 fill and 1.5px #5A5A64 edge; checked turns violet fill with a white drawn tick; hover edge #B9AEFF; disabled at 0.3 opacity.

### Stepper chips (signature)
Three 14px-radius chips, 4 x 12px padding, 12px SemiBold, joined by small dim chevrons. Current: violet border, #221E3D fill, #C9C1FF text. Finished: #1F5F59 border, #12302D fill, #5EE0D3 text. Ahead: #333338 border, #1C1C20 fill, #8A8A93 text. Advanced counts as the Check step.

### RAM strip (signature)
Panel fill, 6px radius, 11 x 16px padding. Label over value (11px dim over 16px Bold) for usable, in use and available; an 8px commit bar (violet, amber at 85% and above) under a caption with the percentage; health word right-aligned. Refreshes every 2 s.

### Data grids
Surface fill, 1px border, horizontal #26262B rules only, alternating #1A1A1E rows, #202026 header with dim SemiBold text, 34px rows, no cell focus box. Row hover #24242B, selected #2A2550. Rows that cannot be selected drop to 0.8 opacity but stay visible with their blocked reason in Status. Empty states are a centered dim sentence over the grid.

### Risk pill
9px radius, 2 x 8px padding, 11px SemiBold. Low: teal border, #12302D fill, #5EE0D3 text. Medium: amber border, #33290E fill, #FFD166 text.

### Findings list
A card (#1E1E22, 6px radius) of rows, each a colored status mark, a 13px SemiBold title and a 12px dim detail. Order: actions, then warnings, then checks that could not run; "Nothing needs doing" appears when there is nothing else.

### Gate banner
Amber-brown (#221E12, #6B5418 edge, #F1E3BE text), 6px radius, 8 x 14px padding, with an attention mark and an optional "Restart as administrator" button. Shown only when a managed PC, a different account or missing admin rights changes what can run.

### Tabs (Advanced)
6px top-rounded tabs on panel fill, dim 13px SemiBold, 8 x 16px padding; hover #28282E with white text; selected takes the surface fill and a violet border and label, joining the content panel.

### Activity log and status bar
A 68px console (#0D0D0F, teal-gray Consolas 11px) with time-stamped lines and a hidden scrollbar, then an 11px dim status line: last message left, Administrator or Standard user and version right.

## Do's and Don'ts

### Do:
- **Do** lead every step page with one sentence (24px SemiBold) and one dim reason line before any grid or control.
- **Do** keep teal (#2EC4B6), amber (#FFB703) and red (#E63946) for healthy, attention and destructive meanings only.
- **Do** give each step page exactly one violet-fill (#5B4BD6) primary button, bottom right, with the count in its label.
- **Do** show what each change costs in a dim "What you lose" column, and keep blocked rows visible at 0.8 opacity with their reason (0.8 keeps the dim column at 4.8:1; 0.55 fell to 3:1).
- **Do** keep step motion to 180 ms ease-out, and skip all motion when Windows animations are off.
- **Do** separate surfaces with tonal steps and a 1px #333338 border.

### Don't:
- **Don't** add a "Boost" button, a score, or a first screen of toggles; per-tweak control lives in Advanced.
- **Don't** use drop shadows or glows; this world is flat.
- **Don't** use violet for health states or amber, teal or red as decoration.
- **Don't** introduce a second typeface beyond Segoe UI and the Consolas log.
- **Don't** change Diskman's shared neutrals; only the accent is RamAltman's own.
