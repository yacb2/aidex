# Visual review — the rubric a page must reach 9 on

A page is handed over only when a reader who never saw its source can understand it. The
contract check reads source and the render probe measures geometry; neither can see a chart
whose ticks read 272.87 / 118.32 / -36.23, or a diagram drawn at twice body size. This
rubric grades what the reader sees, from screenshots, on a 10-point scale.

The grader is the `artifact-grader` agent. It sees the request and the viewport-height tiles of the 1280 px and 390 px
renders (listed by the `<name>-shots.json` manifest from `render-probe.sh --shots`), and nothing else: not the spec, not
the HTML, not the builder's reasoning. A builder who grades its own page approves it.

## Contents

- [What the probe already measured](#what-the-probe-already-measured)
- [The ten points](#the-ten-points)
- [Verdict](#verdict)
- [Output format](#output-format)
- [Two calibration anchors](#two-calibration-anchors)

## What the probe already measured

`render-probe.sh` runs before the grader and fails on geometry (text over text, svg text
outside its svg, svg text drawn under 11 px at 390 px, an unfilled outline whose stroke
crosses figure text, a `::: graph` node label wider or taller than its node's shape: `graph-label-outside-its-node`, a spill or cut, a fixed control over text, sideways scroll, a raster
of 800 px or more drawn under half its width at 390 px: `raster-shrunk`, fixed by putting the
image in a zoomable figure (`zoom=yes` on the `figure` block; cropping only a single-element shot, never a context shot: `figures.md`); a table that scrolls
sideways with no visible written notice under it: `table-scroll-no-cue`, fixed by using the
kit's `.tw` wrapper, whose composer adds "desliza →" while it scrolls, since the fade alone is
not a cue) and on the
three rendered contract classes: `text-style-drift` (a kit class rendering at another
font size than it declares), `figure-text-contrast` (svg text under 4.5:1, light and
dark scheme) and `svg-label-outside-its-box`. A page reaches the grader clean of those,
so the rubric grades what no measurement decides.

`render-probe.sh --contract <class>` runs that one class alone, without the geometry
checks, and ends with one line `CONTRACT <class> findings=<n>` (the defect gate reads it;
a crash exits 4 without it). It adds one check the default run leaves out:
`--contract text-style-drift` also fails an svg text whose font family is not the kit's
`--sans`, `--mono` or `--serif` stack. That half stays out of the default probe until the
owner rules whether an author's font override inside a figure is allowed; until then,
line 3 below is where a figure in a foreign font loses its point.

`check-artifact` also warns (never fails) on two line-7 defects before the grader runs:
`cross-number-chart` (a chart value that no same-kind cell of its table row carries) and
`table-header-unit` (a column of bare numbers under a time or money header with no unit). So
for line 7 the grader no longer compares chart marks with table cells or looks for a missing
unit on time and money columns; it still judges a figure that the prose gives differently from
a table or chart, a unit missing anywhere else (sizes, rates), and a missing sample size. The check
is blind to a percent chart beside bare cells under a `Share (%)` header (the unit is in the
header, the cells carry no `%`), so the grader still compares those.

## The ten points

| # | Line | pts | What costs points |
|---|---|---|---|
| 1 | The first screen answers the request | 2 | (A leading `<id> · ` on the H1 is the work id the title-work-id contract requires on a page under `.context/reports/`: a session name, a BL id, a ticket, or the slug a work with no id is filed under. It is never a defect and never a FIX, even when it reads like a file slug or a machine name; grade the title after it. On a consultation page the id is followed by `ronda N · ` / `round N · ` (BL-974): the round the page is in, also never a defect and never a FIX.) The title restates the topic instead of the finding; the reader has to scroll to learn what the page concludes; a consultation's questions are not visible as questions |
| 2 | Every figure reads without its table | 2 | Ticks at data extremes instead of round values; no labelled zero on a mixed-sign axis; no value on bars whose magnitudes differ by 10x or more, so small bars vanish; no axis title or unit; legend far from the marks |
| 3 | Diagrams are drawn for the page | 1 | Text larger than body text, or a different font family; a decision node much wider than its text; a flow stacked vertically when it fits across; boxes of wildly different sizes for equal-weight steps; an edge label far from its edge; a screenshot cropped when the page or shell around the thing was the point (the full capture plus an outline on the changed part is the fix, `figures.md`) |
| 4 | Nothing overlaps, is cut, or scrolls sideways | 2 | (A line cut at a screenshot tile's edge is not a defect: the next tile repeats it whole. A fixed or sticky element appears on every tile, where a scrolled reader sees it: that is one element, not a repeated defect.) Any text over other text; any label cut at a figure's or card's edge; a fixed control over body text; horizontal scroll on mobile. Each distinct instance costs 1, capped at 2 |
| 5 | Mobile reads as well as desktop | 1 | Figure text under about 11 px at 390 px; tables that need sideways scroll with no visible cue; a composer or bar covering content for good (the last content stays under it at the page end, or it takes more than a fifth of the 390 px viewport). A sticky bar that content scrolls clear of, seen over a different strip on each tile, is not a defect. When the handoff carries the profile line `viewports: desktop`, this line is a full point marked `n/a (desktop-only profile)`; line 4 still checks the 390 tiles for overlap, cut text and sideways scroll |
| 6 | Hierarchy and density | 1 | Walls of prose where a table or list would read faster; more than three facts of one shape in a paragraph; headings that do not say what the section found; decorative elements with no meaning |
| 7 | Numbers are consistent | 1 | A figure, a table and the prose disagree on a value; a number without its unit or sample size where the request depends on it |

**A question about something the page does not show caps the SCORE at 8 (BL-992).** A
consultation item that asks the reader to decide on a text (a draft message, email,
comment, reply) or other content that no tile shows, or that points elsewhere for it ("the
text is in the chat"), costs its line (1 or 6) like any defect, and the total is then at
most 8 whatever the other lines hold: the reader cannot answer it, so the page is a `fix`,
never a `hand over`. Name the item id in the reason and put the fix first in FIXES (paste
the full text into that item).

**An image the reader is asked to approve that is too small to judge caps the SCORE at 8
(BL-1017, owner 2026-12-21).** When a consultation item asks about how something looks
(approve these screenshots, pick a style, accept a capture), each image it asks about must
show alone at the content column's full width, with its label and one line on what to look
at, and open full size on click; two side by side only when the pair reads as one (before
and after, light and dark). A defect, named by item id: three or more images in one row, a
grid of thumbnails, a contact sheet (one image that pastes several screens together, each
a fraction of the column), or an approval image with no label. It costs line 1 like any
defect, and the total is then at most 8: a page that asks for an approval the reader
cannot see is a `fix`, never a `hand over`. The fix goes first in FIXES: one figure per
screen, each at full width with `title=` and `look=` (`figures.md` § Screenshots for
approval).

Score 10 only when no line loses anything. Half points are not used: a line either holds or
names its defect.

## Verdict

| Total | Verdict | What happens |
|---|---|---|
| 9-10 | hand over | The page opens for the owner |
| 7-8 | fix | The grader's deductions, in priority order, are the builder's next edits; re-probe and re-grade |
| 0-6 | rebuild | The structure is wrong (a figure that cannot carry its data, a page that does not answer its request): rebuild the section, not patch it |

At most three fix rounds. A page still under 9 after them is handed over **with the
remaining deductions stated in the hand-over message**, never silently.

## Output format

The grader returns exactly this block, so a script can read it:

```
SCORE <total>/10
1 <pts>/2 <reason or "ok">
2 <pts>/2 <reason or "ok">
3 <pts>/1 <reason or "ok">
4 <pts>/2 <reason or "ok">
5 <pts>/1 <reason, "ok" or "n/a (desktop-only profile)">
6 <pts>/1 <reason or "ok">
7 <pts>/1 <reason or "ok">
FIXES
- <most important fix first, concrete: which figure, which element, what to change>
```

When a tile is illegible the grader returns `INVALID: unreadable <tile file>` (reason on line 2) instead of
`SCORE`: an alternative first line, never a score of 0 and never a grade over unread tiles.

**When the handoff carries a DUTIES list (BL-504, `save-reply.sh`'s output over a
consultation round built from a reply)**, add one more block, one line per duty in the
same order, judged from the screenshots the same way as every other line — met only
when you can point at what satisfies it:

```
DUTIES
<id> [<marker>] met|not-met <what you saw, or what is still missing>
```

A `not-met` duty caps the SCORE at 8 regardless of the rubric total: a page that reads
well but leaves an owed duty unpaid is a `fix`, never a `hand over`.

## Two calibration anchors

Both come from the 2026-09-24 blind review (`aidex_ws/.context/experiments/2026-09-24-artifact-route-ab/`),
scored by the owner on a 1-5 scale.

**Scored 5 (a 10 here), a figure page.** Its title states the finding: no depth band is
positive under Opus 5.5. The bar chart has round ticks (0 / +100 / +200) with the zero labelled,
a value on every bar (+272,87 above, -36,23 below), an axis title and an x-axis caption,
the legend beside the plot, and a table under the chart with n and negatives per band. The
flow diagram runs left to right in the page's sans font at body size or smaller, with a
compact decision node, a sublabel under each step and the dashed branch explained in a caption.

**Scored 2 (about a 4 here), the same request.** Its chart puts ticks at 272.87 / 118.32 /
-36.23 with no zero tick and no bar values, so the negative bars read as noise next to the
outlier. The flow diagram is monospace at about twice body size, stacked vertically, with a
decision diamond as wide as the page. The theme toggle sits over the chart caption. Nothing
is geometrically broken except the toggle; the page loses its points on lines 2, 3 and 4.
