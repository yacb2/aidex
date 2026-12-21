#!/usr/bin/env python3
"""spec_build.py — a page spec becomes artifact-kit HTML.

The second of the two layers `references/03-spec-grammar.md` describes. The
tokenizer (`spec_parser.py`) knows shape only; this file knows MEANING: which
block types exist (`references/04-block-vocabulary.md`), which attrs each one
takes, which are required, and what may nest inside what. Every rejection names
the block type and the attribute, and carries the spec line it came from.

Three properties this file is written to keep, in the order they are load-bearing:

1. **It emits the kit's own markup, verbatim.** Every emitter mirrors a shape
   that already exists — `assets/templates/consultation-block.html.template`,
   `scripts/dash/gallery_items.py`, the corpus pages `04-block-vocabulary.md`
   quotes — so the output passes `check-artifact.sh` for the same reasons a
   hand-written page does. No rule of the contract is special-cased for a
   spec-built page and none may be.

2. **Ids are preserved byte-exactly.** A `#id` becomes `id=`, `data-id=` and the
   anchor the rail links to, unchanged: not lowercased, not slugged, not
   re-numbered. Phase 3's corpus conversion asserts exact preservation, and §8.1
   of the artifact reference is why — a reply that says "on Q3 I disagree" has to
   still mean the same claim after the next round.

3. **The build is deterministic.** Same spec in, byte-identical HTML out: no
   clock, no `id()`, no set or dict iteration order that the spec did not write.
   `attrs` is an insertion-ordered dict and every list is the document's own.
   The only non-determinism on the page comes from the WRAP
   (`artifact-built`, BL-439), which is a stamp the reader asked for, deliberate, and outside
   `build()`.

Prose is rendered by `dash/md_body.py` and by nothing else (Q7 of the plan). Two
cases the corpus needed and that module lacked were added THERE, in place, not
forked: a right-aligned separator cell (`---:`) marks a `num` column, and
`[text]{.pill .high}` is the inline form of `pill` and `chip`.

Registering a block type
------------------------
`register("chart", emit_chart)` — that is the whole seam, and `@emitter("chart")`
is the decorator spelling of it. Give the emitter the signature
`fn(node, ctx) -> str` and, if it may only live in certain parents, one entry in
`PARENTS`; nothing in the dispatch, the nesting table or the CLI has to be
reshaped. The two blocks that DRAW — `chart` (Phase 2) and `diagram` (Phase 6) —
register from here and keep their grammar and their geometry in a module of
their own (`chart_svg.py`, `diagram_layout.py` + `diagram_svg.py`): the emitter
is the attr vocabulary and the refusals that name the FENCE's line, and nothing
else. Everything about a row or a box is over there.
"""

import argparse
import base64
import contextlib
import html as htmllib
import io
import json
import os
import re
import shlex
import struct
import subprocess
import sys
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "dash"))

import chart_svg                                # noqa: E402
import check_artifact                           # noqa: E402
import contract_defects                         # noqa: E402
import diagram_layout                           # noqa: E402
import diagram_svg                              # noqa: E402
import gallery_items                            # noqa: E402
import graph_svg                                # noqa: E402
import md_body                                  # noqa: E402
from _usage import UsageParser, usage_exit      # noqa: E402
import wrap_report                              # noqa: E402
import spec_parser                                # noqa: E402
from spec_parser import BlockNode, SpecSyntaxError, parse   # noqa: E402,F401

esc = md_body.esc

WRAP = os.path.join(HERE, "wrap-report.sh")

LANGS = ("es", "en")

# Kit chrome, in the page's language. Same two languages `gallery_items.py`
# carries, and the strings are its neighbours: a page half in each is what a
# third source of these would produce.
STRINGS = {
    "es": {
        "item_notes": "Notas sobre esto",
        "item_placeholder": "Lo que las opciones no cubren…",
        "item_open_placeholder": "Tu respuesta…",
        "notes_badge": "notas",
        "notes_label": "Notas de la página",
        "notes_placeholder": "Lo que no encaja en ninguna pregunta…",
        "group_notes_label": "Notas de este bloque",
        "group_notes_placeholder": "Lo que afecta a todo el bloque…",
        "copy": "Copiar mis respuestas",
    },
    "en": {
        "item_notes": "Notes on this one",
        "item_placeholder": "Anything the options do not cover…",
        "item_open_placeholder": "Your answer…",
        "notes_badge": "notes",
        "notes_label": "Notes for the whole page",
        "notes_placeholder": "Anything that fits no question…",
        "group_notes_label": "Notes on this block",
        "group_notes_placeholder": "Anything about the block as a whole…",
        "copy": "Copy my answers",
    },
}

# The option-line separator: ` — ` splits the LABEL the composer pastes from the
# HINT the page shows beside it. The corpus writes every option that way
# (04-block-vocabulary.md § item), and the label has to stay short because it is
# what travels in the reply.
HINT_SEP = " — "
RECOMMENDED = "{recommended}"
# The words an item's boolean attrs (free, proposal) take, and the negatives an
# author might write for `decided=` meaning "not decided". decided= is a flag
# (YES_VALUES) or a verdict text, so only the negatives are refused, and not
# when the item has an option of that label (`decide --verdict No`).
YES_VALUES = ("yes", "true")
NO_WORDS = ("no", "false", "0")
CHOSEN = "{chosen}"       # BL-496: a decided item's winning option, checked, not recommended
# BL-822: an OPEN item's option the reader picked beside an ask last round:
# preselected (checked) on the next round, the item still asked.
PROVISIONAL = "{provisional}"
REC_MARK = re.compile(r"\s*(?:" + re.escape(RECOMMENDED) + "|" + re.escape(CHOSEN)
                      + "|" + re.escape(PROVISIONAL) + r")\s*")
# The plain form of a label or verdict: one definition, in md_body (BL-545).
PLAIN = md_body.PLAIN

# The two inline types. They are NOT fences: a one-word span in the middle of a
# sentence cannot be a block, and a fence for it would only be a way to get it
# wrong. Same for `num`, which is a column marker. Naming them here turns
# "unknown block type" into the sentence that says where they really live.
INLINE_HINT = {
    "pill": 'write it inline in prose: `[confianza alta]{.pill .high}`',
    "chip": 'write it inline in prose: `[deferred]{.chip .chip-kill}`',
    "num": "mark the column right-aligned in the table's separator row "
           "(`|---:|`); `num` is a column marker, not a block",
}


class SpecBuildError(Exception):
    """A spec whose SHAPE is fine and whose MEANING is not.

    Separate from `SpecSyntaxError` on purpose: an unknown block type, an
    unknown attr key and a missing required attr all tokenize, and this is the
    layer that knows enough to say which alternatives exist.
    """

    def __init__(self, line, message):
        self.line = line
        self.message = message
        super().__init__("line %d: %s" % (line, message))


class BuildContext:
    """What every emitter may read: the page's language and where the spec sits.

    `base_dir` is the spec file's directory — a `rows=` path is relative to the
    spec, never to the cwd, because the same spec must build from anywhere.
    `page` is the page being built (`-o`), where a gallery copies its captures;
    None for a body that is not written as a page (BL-474).
    """

    def __init__(self, lang="es", base_dir=".", page=None, warnings=None):
        if lang not in LANGS:
            raise SpecBuildError(0, "unknown page language %r (known: %s)"
                                 % (lang, ", ".join(LANGS)))
        self.lang = lang
        self.base_dir = os.path.abspath(base_dir)
        self.page = page
        self.s = STRINGS[lang]
        self.tree = ()      # the parsed spec, set by `build` (a gallery reads its items)
        # (check, spec line, message) build warnings; the CLI prints them.
        self.warnings = [] if warnings is None else warnings
        # BL-841: ledger line -> the row keys `emit_ledger` did not render.
        self.hidden_rows = {}
        # BL-1017: id() of each figure an item lays out, the only place
        # `side=yes` means anything.
        self.item_figures = set()


# --- the dispatch table ------------------------------------------------------
EMITTERS = {}
# Where a block type may appear. `None` is the document's top level. A type with
# no entry may appear anywhere. Keep an entry here only for a type whose
# placement the CONTRACT cares about — check_artifact.py's consult-shape rules
# are the reason every one of these exists.
#
# `item` used to be `("group",)` only. It is not, since Phase 3: 4 of the 30
# sampled pages (13%) write a decision outside any block, and a spec that
# cannot say what a real page says is a spec that cannot convert the corpus.
# The RULE has not gone anywhere — check_artifact.py's `check_shape` fails
# exactly this, names the item, and cites § 8.4, and `wrap-report.sh --out`
# runs it before the page lands, so an ungrouped item still cannot ship. What
# went is the SECOND copy of the rule, here, which refused the page before the
# owner of the rule could speak. One owner per rule; this is not it.
PARENTS = {
    "masthead": (None,),
    "group": (None,),
    "notes": (None,),
    "gallery": (None,),
    "item": (None, "group"),
}


def register(block_type, fn, parents=None):
    """Add a block type to the dispatch table. The seam Phases 2 and 6 use."""
    EMITTERS[block_type] = fn
    if parents is not None:
        PARENTS[block_type] = tuple(parents)


def emitter(block_type, parents=None):
    def deco(fn):
        register(block_type, fn, parents)
        return fn
    return deco


# --- attr plumbing -----------------------------------------------------------
def _attrs(node, allowed, required=(), need_id=False, forbid_id=False,
           id_why=None):
    """Validate a node's attrs against one block type's vocabulary.

    `id_why` replaces the default reason an #id is required. `section` needs
    one for the rail and for nothing else — its id is not a `data-id`, no reply
    names it — and a refusal that says otherwise sends the author looking for a
    paste key that does not exist.
    """
    for key in node.attrs:
        if key not in allowed:
            raise SpecBuildError(
                node.line,
                "`%s` takes no attr %r (it takes: %s)"
                % (node.block_type, key,
                   ", ".join(sorted(allowed)) or "none"))
    for key in required:
        if not node.attrs.get(key, "").strip():
            raise SpecBuildError(
                node.line, "`%s` needs a non-empty %s=\"…\""
                % (node.block_type, key))
    if need_id and not node.id:
        raise SpecBuildError(
            node.line,
            "`%s` needs an #id — %s"
            % (node.block_type,
               id_why or "it becomes the block's id, its data-id and the "
                         "rail's anchor, and it is what a reply names"))
    if forbid_id and node.id:
        raise SpecBuildError(
            node.line, "`%s` takes no #id" % node.block_type)
    return node.attrs


def _refuse_prose_fence(node):
    """`::: prose` is not an authorable fence. Raised, never rendered.

    `prose` is registered because it is the type the TOKENIZER gives a run of
    markdown outside any fence, and registering it is what makes that run build.
    Spelling it as a fence is a different node: its body lives in a prose CHILD,
    so `node.text` is empty and the whole body — paragraphs, lists, tables —
    left the page with no error and no line number, on a page `check-artifact`
    then passed. `04-block-vocabulary.md` already says `prose` is "Not a fence.";
    `pill`, `chip` and `num` get a refusal naming where they really go, and this
    is the same sentence for the fourth. REFUSING rather than rendering the
    children, because a `::: prose` fence means the author thought prose needed
    a wrapper: the honest answer is that it does not, and a builder that quietly
    made it work would keep that misunderstanding alive in every later spec.
    """
    raise SpecBuildError(
        node.line,
        "`prose` is not a fence — a run of markdown outside any block IS "
        "prose, and this one has no wrapper to add. Delete the `::: prose` "
        "line and its closing `:::`; the body stays exactly where it is")


def _refuse_empty_aside(node):
    """A `note` or `callout` with no body. Raised, never rendered.

    Both are framed boxes, so an empty one is not nothing on the page: it is a
    bordered bar with nothing in it — above the options of every item that
    carried one, on the consultation that found it — and the build exited 0.
    """
    raise SpecBuildError(
        node.line, "`%s` is empty — an aside with no body renders as an empty "
        "framed box: write what it says, or delete the fence" % node.block_type)


def _no_children(node):
    for child in node.children:
        if child.block_type == "prose" and child.authored:
            _refuse_prose_fence(child)
        if child.block_type != "prose" or child.text.strip():
            raise SpecBuildError(
                node.line, "`%s` takes no body" % node.block_type)


def _prose_lines(node):
    """The node's body as markdown lines, refusing any nested fence.

    For the types whose body is prose and nothing else. A nested fence there is
    not a richer block, it is a block in the wrong place, and letting it through
    would put a `<section>` inside an `<h3>`.
    """
    out = []
    for child in _prose_children(node, "prose"):
        out.extend(child.raw_body)
    return out


def _prose_children(node, body):
    """The children of a leaf block, each one a prose run; a nested fence is
    refused, naming what the block's `body` is. Shared by `_prose_lines` and
    `_data_lines`, whose refusals are one and the same."""
    for child in node.children:
        # An authored `::: prose` is a FENCE, not one of this body's prose runs:
        # its lines are in its own children, so folding it in here would take
        # the empty `raw_body` and drop the body.
        if child.block_type == "prose" and child.authored:
            _refuse_prose_fence(child)
        if child.block_type != "prose":
            # The PLACEMENT message first when there is one: "`item` may only
            # appear in `group`" tells the author where the block belongs, and
            # "this body is prose" only tells them where it does not.
            _check_parent(child, node.block_type)
            raise SpecBuildError(
                child.line, "`%s` cannot contain a `%s` block — its body is "
                "%s" % (node.block_type, child.block_type, body))
        yield child


def _classes(base, node):
    return " ".join([base] + list(node.classes))


def _plain_text(html):
    """Rendered inline HTML -> its visible text (tags dropped, entities decoded)."""
    return htmllib.unescape(re.sub(r"<[^>]+>", "", html))


def _unwrap_p(html):
    """`<p>x</p>` -> `x`, when that is the whole fragment.

    The corpus writes a one-paragraph `.note` as bare text inside the div, and
    `<p>` inside it picks up a margin the kit never styles away.
    """
    if html.startswith("<p>") and html.endswith("</p>") \
            and "</p>" not in html[:-4]:
        return html[3:-4]
    return html


# --- the emitters ------------------------------------------------------------
@emitter("prose")
def emit_prose(node, ctx):
    if node.authored:
        _refuse_prose_fence(node)
    return md_body.fragment(node.text)


def _sec_head(eyebrow, heading):
    """The `.sec-head` block `section` and `group` both open with."""
    out = ['  <div class="sec-head">']
    if eyebrow:
        out.append('    <p class="eyebrow">%s</p>' % md_body._inline(eyebrow))
    out.append("    <h2>%s</h2>" % md_body._inline(heading))
    out.append("  </div>")
    return out


@emitter("section", parents=(None,))
def emit_section(node, ctx):
    """A page section that is not a `group`: an id, an eyebrow, an h2, a body.

    19 of the 30 sampled pages open their visual section, their ledger section
    or a reference section with `<section id="…"><div class="sec-head">` — 106
    of them in all — and until this block the grammar had no spelling for it, so
    the conversion wrote the head's two strings as loose prose at the document's
    top level. That is not merely untidy markup, it fails the page twice:

      * `check_artifact.check_shape` strips a `.sec-head` subtree before it
        looks for a preamble, so the same strings as a bare `<p>` + `<h3>` are
        "prose before the first block";
      * `check_artifact`'s `rail` rule indexes `.main > section[id]`, so an
        `<h2>` that is not inside one is a heading missing from the rail.

    Nine of the sampled pages failed the first and, once the head was a real
    `.sec-head`, the second — on pages whose ORIGINALS pass both.

    The `#id` is required for that second reason and for no other: it is the
    rail's anchor, it is not a `data-id`, and nothing composes a reply from it.
    `group` emits the same `.sec-head` and keeps its own attrs, because a
    group's head also carries the block's NAME (`data-title`), which a section
    does not have.
    """
    a = _attrs(node, {"eyebrow", "heading"}, required=("heading",),
               need_id=True,
               id_why="the rail indexes `.main > section[id]`, so a section "
                      "without one keeps its <h2> out of the page's index. It "
                      "is not a data-id and no reply names it")
    if all(_blank_prose(c) for c in node.children):
        raise SpecBuildError(
            node.line, "`section` %s has a heading and no body: an empty "
            "section is a heading over nothing, so write its body or drop it"
            % node.id)
    classes = " ".join(node.classes)
    out = ['<section%s id="%s">'
           % (' class="%s"' % esc(classes) if classes else "", esc(node.id))]
    body = [h for h in emit_children(node, ctx) if h]
    # BL-841: a ledger whose every row is in the composer's fold renders
    # nothing; a section left with only its head is the "heading over nothing"
    # refused above, so it is not drawn — except `#sec-ledger` on a page with
    # no masthead, where it is the only anchor the composer's Decided section
    # has once nothing is open (with a question open the section follows the
    # last open block, BL-860), and check-artifact `decided-section-anchor`
    # requires it on every round. A section that stays keeps
    # its heading and eyebrow, the author's text: the build names the hidden
    # rows rather than rewrite a count it cannot read.
    hidden = [k for c in node.children for k in ctx.hidden_rows.get(c.line, ())
              if c.block_type == "ledger"]
    dropped = not body and not (node.id == "sec-ledger" and not any(
        n.block_type == "masthead" for n in ctx.tree or ()))
    if hidden:
        ctx.warnings.append((
            "ledger-rows-hidden", node.line,
            "`section` %s: ledger rows %s are not rendered, the fold of "
            "decided items shows them (BL-841); %s" % (
                node.id, ", ".join(hidden),
                "the section held nothing else, so it is not drawn: a link "
                "to #%s now points nowhere" % node.id if dropped else
                "if this section's heading or eyebrow counts its rows, "
                "update it")))
    if dropped:
        return ""
    out.extend(_sec_head(a.get("eyebrow"), a["heading"]))
    out.extend(body)
    out.append("</section>")
    return "\n".join(out)


def _unfenced(lines):
    """Each prose line paired with whether it sits OUTSIDE a ``` / ~~~ fence,
    by `md_body.fence_state`. The masthead's `# ` title scan
    read a `# install` comment inside a fenced command as a second title
    (BL-477)."""
    fence = None
    for ln in lines:
        before, fence = fence, md_body.fence_state(ln, fence)
        yield ln, before is None and fence is None


# BL-714: `study` lets check questions follow the teaching section they test;
# check_artifact.py's check_shape reads the meta this emits.
PROFILES = ("study",)


@emitter("masthead")
def emit_masthead(node, ctx):
    a = _attrs(node, {"title", "eyebrow", "byline", "visual", "lang", "dropped-ids",
                     "retitled-ids", "profile", "work-id"},
               forbid_id=True)
    if "profile" in a and a["profile"].strip() not in PROFILES:
        raise SpecBuildError(
            node.line, "`masthead` profile=%r is not a profile (valid: %s)"
            % (a["profile"], ", ".join(PROFILES)))
    # A masthead may carry a framed aside, in the position it was written. One
    # sampled page opens with
    # two `.note` divs under its standfirst, and both are about the page as a
    # whole rather than about any one block — which is exactly the opening
    # block's job. `_segments`, not `_prose_lines`, because the asides sit AFTER
    # the standfirst and a joined body loses that.
    segments = _segments(node, ASIDES)
    title = a.get("title", "").strip()
    # A `# ` line in the body is the title when no attr gives one — that is how
    # the worked example writes it, and it keeps the spec readable as markdown.
    #
    # BOTH forms on one masthead is REFUSED rather than resolved. `title=` used
    # to "win" only the h1: the `# ` line stayed in the body, rendered as a
    # stray <h3> under the real title, and — being a heading rather than a
    # paragraph — it also blocked the standfirst promotion, so the next
    # paragraph shipped as bare text. Consuming it instead would delete a line
    # the author wrote, which is the drop this renderer's whole contract is
    # against. Two titles on one masthead is not a precedence question, it is
    # the author having written the title twice; only they know which one they
    # meant.
    stripped = []
    for kind, payload in segments:
        if kind != "prose":
            stripped.append((kind, payload))
            continue
        rest = []
        for ln, outside in _unfenced(payload):
            if outside and ln.startswith("# "):
                if title:
                    raise SpecBuildError(
                        node.line,
                        "`masthead` carries both title=%r and a `# ` line (%r) "
                        "— write the title ONCE: as the attr, or as the `# ` "
                        "line, not both" % (title, ln[2:].strip()))
                title = ln[2:].strip()
                continue
            rest.append(ln)
        stripped.append(("prose", rest))
    if not title:
        raise SpecBuildError(
            node.line, "`masthead` needs a title — either title=\"…\" or a "
            "`# ` line in its body")
    out = ['<header class="%s">' % _classes("masthead", node)]
    if a.get("eyebrow"):
        out.append('<p class="eyebrow">%s</p>' % md_body._inline(a["eyebrow"]))
    wid = a.get("work-id", "").strip()
    h1 = md_body._inline(title)
    # decided on the rendered text, the text the checker reads: `*b*` in a
    # title that starts with the id renders the id away
    if wid and not contract_defects.id_leads(
            wid, htmllib.unescape(re.sub(r"<[^>]+>", "", h1))):
        # the id is the author's literal string: escaped, never read as markdown
        h1 = "%s · %s" % (esc(wid), h1)
    out.append("<h1>%s</h1>" % h1)
    standfirst_taken = False
    for kind, payload in stripped:
        if kind == "block":
            out.append(emit_node(payload, ctx, parent="masthead"))
            continue
        parts = md_body.blocks("\n".join(payload))
        if not parts:
            continue
        if not standfirst_taken:
            # The first paragraph is the standfirst: the strongest thing the
            # page has to say, on the first screen. Same promotion
            # `md_body.render()` already does for a wrapped report. It is the
            # first paragraph of the masthead's OWN prose — an aside written
            # above it is not the page's strongest claim, it is an aside, and
            # promoting whatever came first would have made it one.
            standfirst_taken = True
            first = parts[0]
            out.append(first.replace("<p>", '<p class="standfirst">', 1)
                       if first.startswith("<p>") else first)
            out.extend(parts[1:])
            continue
        out.extend(parts)
    if a.get("byline"):
        out.append('<div class="byline">%s</div>' % md_body._inline(a["byline"]))
    out.append("</header>")
    return "\n".join(out)


@emitter("group")
def emit_group(node, ctx):
    """`title` is the block's NAME; `heading` is the sentence over it.

    They are two different strings on most corpus blocks, and they are read by
    two different audiences: `data-title` is what the rail lists and what the
    composed reply is headed with, so it is short and stable across rounds,
    while the `<h2>` is a full sentence that says what this round found. One
    attr for both shipped the sentence into the reply — 92 characters of prose
    where the paste needs a label — and, on the pages that write only a name,
    an `<h2>` that says nothing. `heading` is optional: without it the h2 is the
    title, which is the one-string page this originally assumed.
    """
    a = _attrs(node, {"title", "eyebrow", "heading"}, required=("title",),
               need_id=True)
    heading = a.get("heading", "").strip() or a["title"]
    out = ['<section class="%s" id="%s" data-id="%s" data-title="%s">'
           % (_classes("consult-group", node), esc(node.id), esc(node.id),
              esc(a["title"]))]
    out.extend(_sec_head(a.get("eyebrow"), heading))
    out.extend(emit_children(node, ctx))
    # The block's own free text (BL-701), always last: page, block and item each
    # carry a notes box, and check-artifact fails a block without one.
    out.append('  <div class="group-notes">')
    out.append('    <p class="fieldlabel">%s</p>' % esc(ctx.s["group_notes_label"]))
    out.append('    <textarea placeholder="%s"></textarea>'
               % esc(ctx.s["group_notes_placeholder"]))
    out.append("  </div>")
    out.append("</section>")
    return "\n".join(out)


def _split_options(lines, line):
    """`(before, options, after)` — the first top-level `-` list of a body.

    An item's options are a bullet list and nothing else: a numbered list stays
    prose (it is a sequence, not a choice), and only the FIRST list is read as
    the option group; a second `-` list is refused by `_refuse_second_list`,
    which walks the body with this function. Continuation lines follow `md_body`'s rule — indented, folded into
    the item above — because the two must agree about where an option ends.

    A ``` / ~~~ CODE FENCE is tracked, with `md_body.fence_state` and not a
    second copy of that regex (the same borrowing `spec_parser.CODE_FENCE`
    does). Without it this was the third line-scanner over one text and the only
    one blind to fences: an item that pasted a `git log` run above its options
    turned the log's `- fix: …` lines into the RADIO BUTTONS and degraded the
    author's real options into a `<pre>` — a reader answering a question that
    was never asked, on a page `check-artifact` passes. An unclosed fence takes
    the rest of the body as code, which is `md_body._blocks`' rule for the same
    input and the reason the two still agree about where an option ends.
    """
    i, fence = 0, None
    while i < len(lines):
        ln = lines[i]
        before, fence = fence, md_body.fence_state(ln, fence)
        if before is None and fence is None and md_body.MARKER.match(ln) \
                and not md_body.ORDERED.match(ln) and not ln[:1].isspace():
            break
        i += 1
    else:
        return lines, [], []
    before, opts = lines[:i], []
    while i < len(lines):
        cur = lines[i]
        if md_body.MARKER.match(cur) and not cur[:1].isspace():
            opts.append(md_body.MARKER.sub("", cur, count=1).strip())
        elif opts and cur[:1].isspace() and md_body.FENCE.match(cur):
            # Folded, the fence put backticks in the option's data-label; split
            # there, every later option fell out as a plain <li> no one can
            # select, and check-artifact passes both (BL-477 review).
            raise SpecBuildError(
                line, "an option cannot carry a code block (%r under option %r); "
                "put the code in the item body, before or after the options"
                % (cur.strip(), opts[-1]))
        elif (opts and cur.strip() and cur[:1].isspace()
              and not cur.lstrip().startswith("|")
              and not md_body.HEADING.match(cur.lstrip())):
            # The same guards `md_body`'s list branch carries (its fourth, the
            # fence, is the refusal above). They have
            # to agree: a line this folded into an option and that one did not
            # would leave the text in the page twice, or in neither.
            opts[-1] += " " + cur.strip()
        else:
            break
        i += 1
    return before, opts, lines[i:]


def chosen_labels(node):
    """The labels of an `item`'s `{chosen}` options (for `spec_verbs.decide`)."""
    return [_option(t)[0] for c in node.children if c.block_type == "prose"
            for t in _split_options(list(c.raw_body), node.line)[1]
            if _option(t)[3]]


def provisional_labels(node):
    """The labels of an `item`'s `{provisional}` options (for `spec_verbs.new_round`,
    which expires the marker once the reader's reply stops carrying that pick)."""
    return [_option(t)[0] for c in node.children if c.block_type == "prose"
            for t in _split_options(list(c.raw_body), node.line)[1]
            if _option(t)[4]]


def option_labels(node):
    """The labels of an `item`'s options, `{recommended}`/`{chosen}`/`{provisional}` stripped
    (for `spec_verbs.decide`, which refuses a verdict that is none of them)."""
    return [_option(t)[0] for c in node.children if c.block_type == "prose"
            for t in _split_options(list(c.raw_body), node.line)[1]]


def has_options(node):
    """Whether an `item` node offers options, read the way `emit_item` reads
    them (the first top-level `-` list of its prose, code fences tracked). For
    `spec_verbs.decide`, which must not record `yes` on an item with options.
    Raises SpecBuildError on a body `_split_options` refuses."""
    return any(_split_options(list(c.raw_body), node.line)[1]
               for c in node.children if c.block_type == "prose")


def _refuse_body_heading(node):
    """Refuse a markdown heading in an item's prose, at the heading's own line:
    the item's h3 is its question, and a `# ` line would open a second heading
    inside it (or, under the rail, one the page's index does not know). Fenced
    code is exempt."""
    for child in node.children:
        if child.block_type != "prose":
            continue
        for i, (ln, outside) in enumerate(_unfenced(child.raw_body)):
            if outside and md_body.HEADING.match(ln):
                raise SpecBuildError(
                    child.line + i, "`item` body has a markdown heading (%r): "
                    "the item's own h3 is its question, so write the line as a "
                    "paragraph, or `**bold**` it" % ln.strip()[:60])


def _refuse_second_list(node):
    """Refuse an item body with a second top-level `-` list, at that list's line.

    Only the first list is read as the options, so an explanation list written
    above the real options became the radio buttons and the real options became
    prose — their `{recommended}` shipped as literal text, or `decided=yes` was
    refused for the wrong reason. Which list the author meant is not readable
    from the source, so the build asks instead of guessing.
    """
    first = None
    for child in node.children:
        if child.block_type != "prose":
            continue
        rest, at = list(child.raw_body), child.line
        while True:
            before, opts, after = _split_options(rest, node.line)
            if not opts:
                break
            if first is not None:
                raise SpecBuildError(
                    at + len(before), "`item` has a second `-` list and only the "
                    "first is its options (line %d)%s: number the explanation "
                    "list (`1.`) or move it into a `note`"
                    % (first, ", so the {recommended} here is never read"
                       if any(_option(t)[2] for t in opts) else ""))
            first = at + len(before)
            at += len(rest) - len(after)
            rest = after


def _option(text):
    """`(label, hint, recommended, chosen, provisional)` from one option line."""
    # The marker is honoured wherever it sits on the option, not only at the
    # end: `label {recommended} — hint`, or on a wrapped option's first line,
    # used to ship it as text with no data-recommended (BL-481).
    # Only outside backtick spans: a quoted `{recommended}` is the author
    # showing the syntax, which check_artifact also treats as quoting (BL-491).
    parts = re.split(r"((?<!\\)`[^`]+`)", text)
    rec = any(RECOMMENDED in p for p in parts[::2])
    chosen = any(CHOSEN in p for p in parts[::2])
    prov = any(PROVISIONAL in p for p in parts[::2])
    text = "".join(p if i % 2 else REC_MARK.sub(" ", p)
                   for i, p in enumerate(parts)).strip()
    label, _, hint = text.partition(HINT_SEP)
    return label.strip(), hint.strip(), rec, chosen, prov


# A hyphen or double hyphen set apart by spaces, in an option with no ` — `:
# the author meant a hint and used the wrong dash.
_WRONG_HINT_SEP = re.compile(r"\s(-|--)\s")
_OPT_PAREN = re.compile(r"\([^)]*\)")
# A lone letter in parentheses points at another option ("Igual que (a), pero
# al revés"): a reference, not a reason, so it is set aside before the read.
_OPT_LETTER_REF = re.compile(r"\(\s*[A-Za-z]\s*\)")
# What the kit already adds under every item ("Otra — lo explico en las notas",
# "Todavía no — lo dejo para otra ronda"): a spec option saying the same shows
# the choice twice. A note is the kit's box when the option points AT it (a
# locative: "en una nota", "in the notes", "add a note") or is just the word
# ("Ver nota", "Notes"); "Una nota visible en su propio README" is something
# being decided, so a bare mention in a longer sentence does not count.
_OPT_KIT_DUP = re.compile(
    r"\b(en|in|into|to|a|al)\s+(?:\S+\s+){0,3}?(notas?|notes?)\b"
    r"|^(otra|otro|other)\b|^(todav[ií]a|aún|aun) no\b|^not (yet|now)\b", re.I)
_OPT_NOTE_WORD = re.compile(r"\b(notas?|notes?)\b", re.I)


def _refuse_option_shape(node, opts):
    """Refuse an option label that reads as a second question or repeats a kit
    option (owner complaint, two consultation rounds running).

    A parenthetical reason in the label turns the option into a question of its
    own; the reason belongs in the item body. The kit adds Otra and Todavía no
    to every item, so a spec option for either (or one pointing at the notes
    box) is shown twice. `{recommended}` is not a parenthesis, code spans are the
    author quoting, and a lone `(a)` points at another option, so all three
    are set aside before the read.
    """
    for text in opts:
        label, hint = _option(text)[:2]
        bare = _OPT_LETTER_REF.sub("", re.sub(r"`[^`]*`", "", label)).strip()
        if not hint and _WRONG_HINT_SEP.search(bare):
            raise SpecBuildError(
                node.line, "item %s option %r separates its hint with %r: the "
                "separator is %r (space, em dash, space), as in "
                "`label {recommended}%shint`; a hint with another dash would "
                "become part of the label the reader's reply pastes"
                % (node.id, label, _WRONG_HINT_SEP.search(bare).group(1),
                   HINT_SEP, HINT_SEP))
        why = None
        if _OPT_PAREN.search(bare):
            why = "carries a parenthetical"
        elif (_OPT_KIT_DUP.search(bare)
              or (len(bare.split()) <= 3 and _OPT_NOTE_WORD.search(bare))):
            why = "duplicates an option the kit already adds"
        if why:
            raise SpecBuildError(
                node.line, "item %s option %r %s: use a short verb, put the "
                "reason in the item body, and leave Otra / Todavía no (and the "
                "notes box) to the kit" % (node.id, label, why))


# The framed aside: what `item`, `masthead` and `note` may carry BESIDES their
# own prose. Three of the 30 sampled pages put one inside a decision (11 in
# all), one puts two inside its MASTHEAD, one nests a note inside a note — and
# every occurrence is there for the same reason: the aside qualifies THIS block,
# and moving it out — the only other way to write it — detaches it from what it
# qualifies and, on a page with several decisions, from which one.
#
# One list for the three, because it is one shape. `note` and `callout` are the
# same construct at two volumes (`04-block-vocabulary.md`), so a host that
# accepts the quieter one and refuses the louder one would be an asymmetry with
# no reason behind it. Not an open door either: everything else these could nest
# is refused by `PARENTS` (an item, a group, a masthead, the notes item, a
# gallery), so this list is the whole of what the refusal below has left to say
# no to.
ASIDES = ("note", "callout")

# What an `item` carries on top of an aside: a drawing of the choice it asks.
# Four corpus decisions hold one (a z-index ladder, a before/after, two graphs),
# and placing it before the item detached it from the decision it illustrates.
# All four figure blocks, uniformly — which rung draws it is the ladder's call,
# not the host's. Item only: a masthead or note with a drawing is a page-level
# figure in the wrong place.
FIGURE_BLOCKS = ("figure", "chart", "graph", "diagram", "video")


def _segments(node, nests, carries="prose"):
    """A body in WRITTEN ORDER: `("prose", [line, …])` runs and `("block",
    node)` asides, interleaved.

    `_prose_lines` cannot be used for a body that nests: it joins every run into
    one list and so loses where a nested aside sat. An item that wrote a caveat
    between its question and its options would have had it re-emitted after the
    options — below the thing it was warning about — and a masthead's two asides
    would have come out above its own standfirst.
    """
    out = []
    for child in node.children:
        if child.block_type == "prose":
            if child.authored:
                _refuse_prose_fence(child)
            out.append(("prose", list(child.raw_body)))
            continue
        _check_parent(child, node.block_type)
        if child.block_type not in nests:
            raise SpecBuildError(
                child.line,
                "`%s` cannot contain a `%s` block — it carries %s and an "
                "aside (%s)"
                % (node.block_type, child.block_type, carries,
                   ", ".join("`%s`" % t for t in nests)))
        out.append(("block", child))
    return out


# What may follow a closing `?` in a rendered paragraph: closing inline tags,
# quotes (raw or as the entities md_body emits) and closing brackets.
_QUESTION_CLOSERS = re.compile(
    r'(?:\s|</[a-z]+>|["\'\u201d\u2019\u00bb)\]]|&quot;|&#x27;|&#39;|'
    r'&rsquo;|&rdquo;|&raquo;)+$')
_TRAILING_PAREN = re.compile(r'\s*\([^()]*\)\s*$')


def _closes_on_question(inline):
    """A one-sentence paragraph is a question when its `?` comes last but for
    closing markup, quotes and brackets (`**¿…?**`, `"¿…?"`, `(¿…?)`), or a
    trailing parenthetical (`¿…? (sí o no)`) that qualifies the answer."""
    for text in (inline, _TRAILING_PAREN.sub("", inline)):
        if _QUESTION_CLOSERS.sub("", text).endswith("?"):
            return True
    return False


def _split_question(inline):
    """(situation, heading) for an item's rendered first paragraph. A
    paragraph that does not close on a question is all situation, one sentence
    or several, and the heading is None (ask the title — BL-576). One sentence
    that does (`_closes_on_question`) is the heading whole; several are a
    situation lead and the closing run of `?` sentences is the heading.
    Sentence ends and abbreviations are check_artifact's; a boundary inside a
    tag does not count."""
    ends = []
    for m in check_artifact.SENTENCE_END.finditer(inline):
        before = inline[:m.start()]
        if before.rfind("<") > before.rfind(">"):
            continue
        word = before.split()[-1:] or [""]
        if (inline[m.start()] == "." and
                word[0].lower().strip("([\"'") in check_artifact.LEAD_ABBREV):
            continue
        ends.append(m)
    if not ends:
        return ("", inline) if _closes_on_question(inline) else (inline, None)
    if not inline.rstrip().endswith("?"):
        return inline, None
    cut = [m for m in ends if inline[m.start()] != "?"]
    if not cut:
        return "", inline
    return inline[:cut[-1].start() + 1], inline[cut[-1].end():]


def _is_figure(node):
    return node.block_type == "figure"


def _require_figure_label(node):
    """BL-1017 (owner 2026-12-21): a screenshot in an item is something the
    reader rules on, so it carries its label (`title=`) and one sentence on
    what to look at (`look=`), as a gallery row does. A drawn svg carries its
    own text and is exempt."""
    if node.attrs.get("src", "").strip().lower().endswith(".svg"):
        return
    for key, why in (("title", "its label, shown under the image"),
                     ("look", "one sentence on what to look at in it")):
        if not node.attrs.get(key, "").strip():
            raise SpecBuildError(
                node.line, "`figure` src=%r in an item needs %s=\"…\": %s "
                "(BL-1017)" % (node.attrs.get("src", ""), key, why))


# BL-992: an item that asks the reader to send or approve a draft must show the
# draft. A noun naming a text to send, in the title, heading or lead, plus an
# option that sends it or a lead that points at the text somewhere else.
DRAFT_NOUN = re.compile(
    r"\b(borrador(?:es)?|drafts?|mensajes?|messages?|correos?|e-?mails?|"
    r"whatsapps?|comentarios?|comments?|repl(?:y|ies)|respuestas?|dm)\b", re.I)
DRAFT_SEND = re.compile(
    r"\b(env[ií]\w*|m[aá]nd\w*|publ[ií]c\w*|poste\w*|send\w*|"
    r"post(?:s|ed|ing)?|publish\w*)\b", re.I)
DRAFT_ELSEWHERE = re.compile(
    r"\b(en el chat|en la conversaci[oó]n|en tu ventana|in the chat|"
    r"in the conversation|in your window)\b", re.I)


def _refuse_draft_not_on_page(node, a, head, opts):
    """Refuse an open (or proposed) item about a draft with no fenced block.

    `draft="none: <why>"` declares an item that names a message but owes no
    text (it asks whether one was sent, say); silence is what fails, as for the
    masthead's `visual=`."""
    if "draft" in a:
        if not re.match(r"none:\s*\S", a["draft"].strip()):
            raise SpecBuildError(
                node.line, "`item` %s: draft=%r is not a value (it takes "
                "\"none: <why>\": why this item owes no draft text)"
                % (node.id, a["draft"]))
        return
    if "dropped" in a or (_settled(node) and "proposal" not in a):
        return
    # The lead is the FIRST paragraph, where an item says what it is about
    # (consultation.md § 8.4); a message named only in later context ("until the
    # client answers the mail of d16") is not what the item asks about.
    lead = []
    for kind, payload in head:
        if kind != "prose":
            break
        for ln in payload:
            if ln.strip():
                lead.append(ln)
            elif lead:
                break
        if lead:
            break
    text = " ".join([a.get("title", ""), a.get("heading", "")] + lead)
    noun = DRAFT_NOUN.search(text)
    if not noun:
        return
    sends = [o for o in opts if DRAFT_SEND.search(_option(o)[0])]
    elsewhere = DRAFT_ELSEWHERE.search(text)
    if not sends and not elsewhere:
        return

    def fenced(n):
        return any(md_body.FENCE.match(ln) for ln in n.raw_body) \
            or any(fenced(c) for c in n.children)
    if fenced(node):
        return
    why = ("its text points at %r" % elsewhere.group(0) if elsewhere else
           "it offers %r" % _option(sends[0])[0])
    raise SpecBuildError(
        node.line, "`item` %s asks about a draft (%r) and %s, but the page "
        "carries no copyable block with its text: paste the draft's full text "
        "in the item as a fenced ``` block, near the question, so the reader "
        "decides on what they can read. If the item owes no text to send, "
        "declare draft=\"none: <why>\"" % (node.id, noun.group(0), why))


# BL-925: a proposal item (decided=yes proposal=yes) is answered where it sits,
# so it carries its own what/where/why. The reader must not scroll up to a group
# context or a table to learn what the item changes. What counts is the item's
# own content: its prose, the cells of a table inside it and a note or callout
# nested in it. Not counted: the option lines (split out before this runs),
# fenced code and headings.
PROPOSAL_MIN_WORDS = 12


def _own_words(lines):
    """Words of the largest chunk (a paragraph or a table: lines between blank
    lines) outside fenced code, headings and table separator rows. The largest,
    not the sum: a label line plus a `Fuente:` line is the shape BL-925 refuses."""
    best = cur = 0
    fence = None
    for ln in lines:
        before, fence = fence, md_body.fence_state(ln, fence)
        if before is not None or fence is not None:
            continue
        text = ln.strip()
        if not text:
            best, cur = max(best, cur), 0
            continue
        if md_body.HEADING.match(text) or md_body.SEP_ROW.match(text):
            continue
        if text.startswith("|"):
            text = " ".join(text.strip("|").split("|"))
        cur += len(text.split())
    return max(best, cur)


def _aside_words(node):
    return max([_own_words(node.raw_body)]
               + [_aside_words(c) for c in node.children])


def _item_words(head, tail):
    best = 0
    for kind, payload in head + tail:
        if kind == "prose":
            best = max(best, _own_words(payload))
        elif payload.block_type in ASIDES:
            best = max(best, _aside_words(payload))
    return best


def _refuse_proposal_without_body(node, head, tail):
    if _item_words(head, tail) >= PROPOSAL_MIN_WORDS:
        return
    raise SpecBuildError(
        node.line, "`item` %s is a proposal (proposal=yes) but its own body has "
        "no explanation: write a paragraph, a table or a note of at least %d "
        "words in the item itself saying what it changes, where and why. The "
        "reader answers the item where it sits, so the explanation belongs in "
        "the item, not in the group's context or a table above it"
        % (node.id, PROPOSAL_MIN_WORDS))


@emitter("item")
def emit_item(node, ctx):
    a = _attrs(node, {"title", "heading", "decided", "dropped", "free",
                     "select", "proposal", "draft"}, required=("title",),
               need_id=True)
    # `select=many` is a question whose answer is a SET (BL-454): checkboxes,
    # the kit's `.opts` without `one`. Anything else but `one` is a typo that
    # would otherwise ship radios silently.
    select = a.get("select", "one").strip()
    if select not in ("one", "many"):
        raise SpecBuildError(
            node.line, "`item` select=%r is not a value (it takes: one, many)"
            % select)
    # The composer prefixes the id, so the reply would read it twice;
    # contract_defects owns the predicate (item-title-repeats-id).
    if contract_defects.title_repeats_id(node.id, a["title"]):
        raise SpecBuildError(
            node.line, "`item` title=%r repeats its id %s: the composer "
            "prefixes the id already, so drop it from the title"
            % (a["title"], node.id))
    segments = _segments(node, ASIDES + FIGURE_BLOCKS,
                         "prose, its options, a figure")
    _refuse_second_list(node)
    _refuse_body_heading(node)
    # The option list is the FIRST one in the body, wherever it sits, and the
    # segments before and after it keep their order around it.
    head, opts, tail = [], [], []
    seen = False
    for kind, payload in segments:
        if kind == "block":
            (tail if seen else head).append(("block", payload))
            continue
        if seen:
            tail.append(("prose", payload))
            continue
        before, found, after = _split_options(payload, node.line)
        if found:
            seen = True
            head.append(("prose", before))
            opts = found
            if any(ln.strip() for ln in after):
                tail.append(("prose", after))
        else:
            head.append(("prose", payload))
    _refuse_option_shape(node, opts)
    _refuse_draft_not_on_page(node, a, head, opts)
    if select == "many" and not opts:
        raise SpecBuildError(
            node.line, "`item` select=many has no options to tick: list them "
            "with `-`, or drop select=many (free=yes alone asks an open answer)")
    def render(segments, ctx=ctx):
        out, shots, nodes = [], [], []

        def flush():
            # BL-493/BL-626: two or more figures (png, jpg or svg) written
            # together are one `.gal.shots` run the composer's viewer pages
            # through; a lone figure is marked `data-viewer`, so the same
            # viewer opens it. BL-1017 (owner 2026-12-21): every figure is
            # drawn ALONE at the column's full width, never a thumbnail grid
            # (five shots in one grid were too small to approve); `side=yes`
            # sets exactly two side by side, for a pair that only reads as one.
            side = [n for n in nodes if n.attrs.get("side", "").strip() in YES_VALUES]
            if side and len(shots) != 2:
                raise SpecBuildError(
                    side[0].line, "`figure` side=yes puts two figures side by "
                    "side, and this run holds %d: write exactly two adjacent "
                    "figures, or drop side=yes so each shows alone at full "
                    "width" % len(shots))
            if len(shots) > 1:
                out.append('<div class="gal shots" data-cols="%d">\n%s\n</div>'
                           % (2 if side else 1, "\n".join(shots)))
            else:
                out.extend(f if f.startswith("<figure data-viewer")
                           else f.replace("<figure", "<figure data-viewer", 1)
                           for f in shots)
            del shots[:], nodes[:]

        for kind, payload in segments:
            if kind == "block" and _is_figure(payload):
                ctx.item_figures.add(id(payload))
                shots.append(emit_node(payload, ctx, parent="item"))
                _require_figure_label(payload)     # after alt=, which it names first
                nodes.append(payload)
                continue
            if kind == "prose" and not any(ln.strip() for ln in payload):
                continue                  # blank lines between figures keep the run
            flush()
            if kind == "block":
                out.append(emit_node(payload, ctx, parent="item"))
            else:
                out.extend(md_body.blocks("\n".join(payload)))
        flush()
        return out

    parts = render(head)
    # The h3 is the QUESTION and data-title is the short name the composed reply
    # is headed with — two different strings on every corpus item. The first
    # paragraph of the body is the question; an item that opens with something
    # else keeps it and asks its title instead.
    if a.get("heading", "").strip():
        # BL-652: an explicit `heading=` is the h3 whole. A first paragraph is
        # the situation lead under it, as for a title-headed item (BL-576).
        question = md_body._inline(a["heading"].strip())
        if parts and parts[0].startswith("<p>") and parts[0].endswith("</p>"):
            parts[0] = '<p class="consult-lead">%s</p>' % _unwrap_p(parts[0])
    elif parts and parts[0].startswith("<p>") and parts[0].endswith("</p>"):
        question, parts = _unwrap_p(parts[0]), parts[1:]
        # A situation lead (BL-514): only its closing question is the heading,
        # or the title when it asks none; the situation is body text under it.
        lead, question = _split_question(question)
        if lead:
            parts.insert(0, '<p class="consult-lead">%s</p>' % lead)
        elif not _settled(node):
            ctx.warnings.append((
                "consult-lead-missing", node.line,
                "`item` %s: its first paragraph is only the question, so it "
                "became the heading and the item has no situation lead under "
                "it. Write the situation (who, which screen, what happens "
                "today) before the question, in that same first paragraph "
                "(consultation.md § 8.4, BL-503/BL-514)" % node.id))
        if question is None:
            question = md_body._inline(a["title"])
    else:
        question = md_body._inline(a["title"])

    # `decided=yes` is a FLAG, and the composer's fold shows the checked option
    # as the verdict: a bare `data-decided` with nothing checked folds to the
    # title alone, and `data-decided="yes"` folds to a bare "yes" (LOOP-006
    # decided-item-without-verdict). So the flag checks the option the author
    # recommended; any other value is the verdict line itself.
    decided = a.get("decided", "").strip()
    # Blank in the plain form the fold shows (BL-545): `decided="**"` is `decided=""`.
    if not PLAIN.sub("", decided).strip():
        decided = ""
    flag, check_recommended = "", False
    # `dropped="<reason>"`: the question left the set (BL-516.4). The item and
    # its id stay on the page, folded and asked of no one, with the reason as
    # its verdict line, instead of a fake decided item.
    if "dropped" in a:
        reason = a["dropped"].strip()
        if not reason:
            raise SpecBuildError(
                node.line, "`item` dropped= needs the reason it left the "
                "question set, e.g. dropped=\"no longer applies\"")
        if "decided" in a:
            raise SpecBuildError(
                node.line, "`item` is both dropped and decided — it left the "
                "question set or it was settled, not both")
        if "proposal" in a:
            raise SpecBuildError(
                node.line, "`item` is both dropped and a proposal — a dropped "
                "item is asked of no one, so drop proposal= (or dropped=)")
        decided = gallery_items.DROPPED_WORD[ctx.lang] + ": " + reason
        flag = ' data-dropped="%s"' % esc(reason)
    chosen_n = sum(1 for t in opts if _option(t)[3])
    if chosen_n > 1 and select == "one":
        raise SpecBuildError(
            node.line, "`item` marks more than one option {chosen} on a "
            "select=one item: it has one winner; keep the marker on it (only "
            "select=many can choose several)")
    if chosen_n and not PLAIN.sub("", a.get("decided", "")).strip():
        raise SpecBuildError(
            node.line, "`item` marks an option {chosen} but is not decided: "
            "{chosen} is the winner of a decided item (decided=yes), so add "
            "decided or drop the marker")
    prov_n = sum(1 for t in opts if _option(t)[4])
    if prov_n and "dropped" in a:
        raise SpecBuildError(
            node.line, "`item` marks an option {provisional} but is dropped: "
            "a dropped item is asked of no one, so nothing is preselected; "
            "drop the marker")
    if prov_n and decided:
        raise SpecBuildError(
            node.line, "`item` marks an option {provisional} but is decided: "
            "{provisional} preselects the reader's provisional pick on an OPEN "
            "item; a decided one marks its winner {chosen} (spec_verbs decide "
            "drops the marker)")
    if prov_n > 1 and select == "one":
        raise SpecBuildError(
            node.line, "`item` marks more than one option {provisional} on a "
            "select=one item: the reader picked one; keep the marker on it")
    # Read in the plain form the fold shows (BL-545): `**yes**` folds to "yes".
    plain = PLAIN.sub("", decided).strip()
    if (opts and plain.lower() in NO_WORDS
            and plain not in [PLAIN.sub("", _option(t)[0]).strip() for t in opts]):
        raise SpecBuildError(
            node.line, "`item` %s decided=%s reads as \"not decided\" but "
            "ships as a verdict: leave decided off to keep the item open, or "
            "write what was decided (decided=yes, or the verdict as text)"
            % (node.id, decided))
    if PLAIN.sub("", decided).strip().lower() in contract_defects.NOT_A_VERDICT:
        flag, check_recommended = " data-decided", True
        recommended = sum(1 for t in opts if _option(t)[2])
        if not recommended and not chosen_n:
            raise SpecBuildError(
                node.line, "`item` decided=%s has no option marked "
                "{recommended} to check, so the page would show no verdict: mark "
                "the option that won, or write the verdict itself as "
                "decided=\"…\"" % decided)
        # One radio group holds one checked input: the parser keeps the last,
        # and the fold would show it as the verdict with no one having chosen.
        if recommended > 1 and select == "one" and not chosen_n:
            raise SpecBuildError(
                node.line, "`item` decided=%s marks more than one option "
                "{recommended} on a select=one item, so it cannot say which one "
                "won: keep the marker on the winner, or write the verdict itself "
                "as decided=\"…\"" % decided)
    elif decided:
        flag += ' data-decided="%s"' % esc(decided)
    if "free" in a and a["free"].strip() not in YES_VALUES:
        raise SpecBuildError(
            node.line, "`item` free=%r is not a value (it takes: %s)"
            % (a["free"], ", ".join(YES_VALUES)))
    if a.get("free", "").strip() in YES_VALUES:
        flag += " data-free"
    # `proposal=yes` (BL-692): decided by the writer THIS round, awaiting the
    # reader's correction. The composer keeps it in place with its options and notes box live
    # instead of folding it away as an earlier round's settled answer.
    if "proposal" in a and a["proposal"].strip() not in YES_VALUES:
        raise SpecBuildError(
            node.line, "`item` proposal=%r is not a value (it takes: %s)"
            % (a["proposal"], ", ".join(YES_VALUES)))
    if a.get("proposal", "").strip() in YES_VALUES:
        if not decided:
            raise SpecBuildError(
                node.line, "`item` proposal=yes needs decided=: a proposal is a "
                "decided point awaiting correction (decided=yes, or the verdict "
                "itself)")
        if not opts:
            raise SpecBuildError(
                node.line, "`item` proposal=yes needs options: a proposal keeps "
                "them live for the reader to re-pick, so list them with `-` and "
                "mark the proposed one {recommended} (or {chosen})")
        # A text verdict skips the flag branch above, yet the proposed option is
        # pre-selected all the same: the composer reads the checked one as the
        # proposal, so a re-pick of it is no correction.
        if not chosen_n and not check_recommended:
            if sum(1 for t in opts if _option(t)[2]) > 1 and select == "one":
                raise SpecBuildError(
                    node.line, "`item` proposal=yes marks more than one option "
                    "{recommended} on a select=one item, so it cannot say which "
                    "one is proposed: keep the marker on that one")
            check_recommended = True
        _refuse_proposal_without_body(node, head, tail)
        flag += " data-proposal"
    # The rail label is data-title, so it must be visible text of the item: when
    # the h3 is a question (or a heading=) that is not the title, the title shows
    # above it as a kicker, rendered inline like the body. data-title carries the
    # marker-free text (no backticks in the rail label or the composed reply).
    title_html = md_body._inline(a["title"])
    title_plain = _plain_text(title_html)
    out = ['<section class="%s" data-id="%s" data-title="%s"%s>'
           % (_classes("consult-item", node), esc(node.id), esc(title_plain),
              flag)]
    if " ".join(_plain_text(question).split()).lower() != \
            " ".join(title_plain.split()).lower():
        out.append('  <p class="eyebrow consult-kicker">%s</p>' % title_html)
    out.append('  <h3><span class="consult-id">%s</span>%s</h3>'
               % (esc(node.id), question))
    out.extend("  " + p for p in parts)
    if opts:
        many = select == "many"
        out.append('  <div class="opts">' if many else '  <div class="opts one">')
        for text in opts:
            label, hint, rec, chosen, prov = _option(text)
            if not label:
                raise SpecBuildError(node.line, "an option with no label")
            if RECOMMENDED in label or CHOSEN in label or PROVISIONAL in label:
                # only a quoted one survives
                raise SpecBuildError(
                    node.line, "option %r quotes `{recommended}`, `{chosen}` or "
                    "`{provisional}` in its label, "
                    "and the label is data-label, which the reply copies: put "
                    "the quote in the hint (after ` — `) or the item body"
                    % label)
            span = md_body._inline(label)
            if hint:
                span += ' <span class="hint">%s</span>' % md_body._inline(hint)
            out.append('    <label><input type="%s" name="%s" '
                       'data-label="%s"%s%s><span>%s</span></label>'
                       % ("checkbox" if many else "radio",
                          esc(node.id), esc(PLAIN.sub("", label)),
                          " data-recommended" if rec else "",
                          " checked" if (prov or (chosen if chosen_n
                                                 else rec and check_recommended))
                          else "",
                          span))
        out.append("  </div>")
    out.extend("  " + p for p in render(tail))
    # The notes box is not optional on any item: a closed choice with nowhere to
    # qualify it loses everything the options do not cover, and check-artifact
    # fails an item without one.
    out.append('  <p class="fieldlabel">%s</p>' % esc(ctx.s["item_notes"]))
    # An optionless item's placeholder must not point at options (BL-468).
    out.append('  <textarea placeholder="%s"></textarea>'
               % esc(ctx.s["item_placeholder" if opts else
                           "item_open_placeholder"]))
    out.append("</section>")
    return "\n".join(out)


@emitter("notes")
def emit_notes(node, ctx):
    a = _attrs(node, {"title"}, required=("title",))
    _no_children(node)
    ident = node.id or "notes"
    # data-id stays the default id (replies key on it); only the visible badge
    # is localised, and only for the id `notes` (default or written out).
    badge = ctx.s["notes_badge"] if ident == "notes" else ident
    return "\n".join([
        '<section class="%s" data-id="%s" data-title="%s">'
        % (_classes("consult-item consult-notes", node), esc(ident),
           esc(a["title"])),
        '  <h3><span class="consult-id">%s</span>%s</h3>'
        % (esc(badge), esc(a["title"])),
        '  <p class="fieldlabel">%s</p>' % esc(ctx.s["notes_label"]),
        '  <textarea placeholder="%s"></textarea>'
        % esc(ctx.s["notes_placeholder"]),
        "</section>"])


def _settled(item):
    """An item that no longer waits for the reader: decided or dropped."""
    return "dropped" in item.attrs or bool(
        PLAIN.sub("", item.attrs.get("decided", "")).strip())


@emitter("gallery")
def emit_gallery(node, ctx):
    a = _attrs(node, {"title", "rows", "lang", "root"},
               required=("title", "rows"), need_id=True)
    # The body is an optional author lead (prose only) rendered above the
    # generated intro; any nested block is refused by `_prose_lines`.
    lead = "\n".join(_prose_lines(node)).strip()
    lead_html = md_body.fragment(lead) if lead else ""
    lang = a.get("lang", ctx.lang)
    if lang not in gallery_items.LANGS:
        raise SpecBuildError(node.line, "`gallery` lang=%r is not one of %s"
                             % (lang, ", ".join(gallery_items.LANGS)))
    # `rows=` is relative to the SPEC (the same spec must build from anywhere).
    # `root=` is a different thing and defaults differently: `gallery_items`
    # documents every tile path as relative to the CHECKOUT ROOT and refuses an
    # absolute one for that reason, so defaulting root to the spec's own
    # directory made every tile of every spec that does not sit at the checkout
    # root resolve to a file:// URL that does not exist — silently, because
    # `check-artifact` never stats a linked image. The default is the checkout
    # the spec is in; `root=` overrides it for a rows document whose paths are
    # relative to something else.
    rows = a["rows"]
    if not os.path.isabs(rows):
        rows = os.path.join(ctx.base_dir, rows)
    root = a.get("root")
    if root is None:
        root = _checkout_root(node, ctx.base_dir)
    elif not os.path.isabs(root):
        root = os.path.join(ctx.base_dir, root)
    # `gallery_items` is a CLI module: its refusals go through `die()`, which
    # writes a line and raises SystemExit. SystemExit is a BaseException, so it
    # escaped `build()` past `except Exception` — a bad `rows=` path killed the
    # caller instead of being a refusal it could report, and no gallery refusal
    # was testable at all (the suite's own helper catches SpecBuildError). The
    # line it wrote is captured and carried into the documented exception, with
    # the spec line every other refusal names.
    # BL-690: a row may depend on a consult item; the gallery needs to know
    # which items the page has, which are settled and which sit before it.
    order = {id(n): i for i, n in enumerate(_walk(ctx.tree))}
    items = {n.id: (_settled(n), order[id(n)] < order[id(node)])
             for n in _walk(ctx.tree) if n.block_type == "item" and n.id} \
        if ctx.tree else None
    err = io.StringIO()
    try:
        with contextlib.redirect_stderr(err):
            doc = gallery_items.load(rows)
            html = gallery_items.render(doc, os.path.normpath(root), node.id,
                                        a["title"], lang, page=ctx.page,
                                        require_look=True, lead=lead_html,
                                        items=items, refuse_bare_rows=True)
    except SystemExit:
        raise SpecBuildError(
            node.line,
            "`gallery` rows=%r was refused: %s"
            % (a["rows"], _said(err, "the rows document is not usable"))
        ) from None
    return html.rstrip("\n")


def _said(err, fallback):
    """The last non-blank line `gallery_items` wrote before its `die()`, or
    `fallback`: the reason a SystemExit from it is carried as a refusal."""
    said = [ln for ln in err.getvalue().splitlines() if ln.strip()]
    return said[-1].strip() if said else fallback


def _checkout_root(node, base_dir):
    """The git checkout `base_dir` is in — the default `root` of a gallery.

    The one environment dependency in this file, and it is explicit on purpose:
    a rows document's tile paths are relative to the checkout root, so the
    builder either knows where that is or must say that it does not. It never
    guesses. For a given spec and a given checkout the answer is fixed, so the
    build stays deterministic; outside a checkout the block is refused with the
    attr that fixes it, rather than emitting tiles that point nowhere.
    """
    try:
        r = subprocess.run(["git", "-C", base_dir, "rev-parse",
                            "--show-toplevel"],
                           capture_output=True, text=True)
        top = r.stdout.strip() if r.returncode == 0 else ""
    except OSError:
        top = ""
    if not top:
        raise SpecBuildError(
            node.line,
            "`gallery` rows are relative to the CHECKOUT ROOT and %r is not "
            "inside a git checkout (or git is unavailable) — give the block an "
            "explicit root=\"…\"" % base_dir)
    return top


def ledger_row_value(title, verdict):
    """The VALUE of the ledger row `spec_verbs new-round` files for a decided
    item: the title, plus ` (verdict)` unless the verdict is the bare "settled"
    flag. One owner: the verb writes it and `emit_ledger` recognises it."""
    v = PLAIN.sub("", verdict).strip().lower()
    return title if v in contract_defects.NOT_A_VERDICT + ("",) \
        else "%s (%s)" % (title, verdict.strip())


@emitter("ledger")
def emit_ledger(node, ctx):
    _attrs(node, set(), forbid_id=True)
    # BL-841: an item still on this page that the composer folds into "N
    # preguntas ya resueltas" (decided, not a proposal) already shows its
    # outcome there; the row `spec_verbs new-round` files for it would print it
    # a second time, unfolded, beside the fold. That row — and only that row,
    # matched by its exact value — stays in the spec, the record the verbs
    # read, and is not rendered. A row with any other value (rewritten with a
    # condition, carried in under a colliding id, or for a dropped item, which
    # new-round never files) is a record the fold does not carry: it renders.
    filed = {n.id: ledger_row_value(
                 clean_item_title(n.id, n.attrs.get("title", "").strip()) or n.id,
                 n.attrs["decided"])
             for n in _walk(ctx.tree or []) if n.block_type == "item" and n.id
             and PLAIN.sub("", n.attrs.get("decided", "")).strip()
             and n.attrs.get("proposal", "").strip() not in YES_VALUES}
    rows = []
    hidden = ctx.hidden_rows.setdefault(node.line, [])
    for ln in _prose_lines(node):
        if not ln.strip():
            continue
        if not md_body.MARKER.match(ln):
            raise SpecBuildError(
                node.line,
                "a ledger is a list of `- key — what was settled` rows; %r is "
                "not one of them" % ln.strip())
        text = md_body.MARKER.sub("", ln, count=1).strip()
        key, sep, value = text.partition(HINT_SEP)
        if not sep:
            # A row with no ` — ` is a row with no KEY: it ships as a `.v` cell
            # alone. It used to be refused, and the refusal was wrong about the
            # contract — `check_artifact.ledger_ids` names the key-less grid as
            # a legitimate `.ledger` in its own docstring ("`.ledger` is also
            # used as a plain grid whose rows have no `.k` key … neither is a
            # violation"), so refusing made a page the contract ACCEPTS
            # unbuildable. 3 of the 30 sampled pages write one.
            #
            # The cell that survives is `.v`, not `.k`: the text is the row's
            # VALUE, and `.ledger .k` is a short mono accent for an id, which
            # would have restyled a sentence into a key and — worse — offered
            # `ledger_ids` a key to harvest item ids out of. A row with no key
            # names no decision, and it must not start to.
            rows.append('  <div><span class="v">%s</span></div>'
                        % md_body._inline(text))
            continue
        if filed.get(key.strip()) == value.strip():
            hidden.append(key.strip())
            continue
        rows.append('  <div><span class="k">%s</span><span class="v">%s</span></div>'
                    % (md_body._inline(key.strip()),
                       md_body._inline(value.strip())))
    # An EMPTY ledger is a ledger — the row count is not the shape (the same
    # reading check_artifact.py's `_ledger_shape` takes). One emptied by BL-841
    # is not drawn: every row it had is in the composer's fold.
    if hidden and not rows:
        return ""
    return "\n".join(['<div class="%s">' % _classes("ledger", node)] + rows
                     + ["</div>"])


@emitter("verdict")
def emit_verdict(node, ctx):
    a = _attrs(node, {"win"}, forbid_id=True)
    rows = [ln for ln in _prose_lines(node) if ln.strip()]
    if len(rows) < 2:
        raise SpecBuildError(
            node.line, "`verdict` takes a pipe table of cells: a header row, "
                       "then one row per cell")
    body = rows[2:] if md_body.SEP_ROW.match(rows[1]) else rows[1:]
    if not body:
        raise SpecBuildError(
            node.line, "`verdict` has a header and no cell: a header row, then "
                       "one row per cell")
    win = a.get("win", "").strip()
    seen_win = False
    out = ['<div class="%s">' % _classes("verdict", node)]
    for row in body:
        cells = md_body._cells(row)
        if len(cells) not in (2, 3):
            raise SpecBuildError(
                node.line,
                "a verdict cell is `| figure | label |` or `| figure | label | "
                "caption |`; this row has %d columns" % len(cells))
        is_win = bool(win) and cells[1].strip() == win
        seen_win = seen_win or is_win
        cell = "<b>%s</b>%s" % (md_body._inline(cells[0]),
                                md_body._inline(cells[1]))
        if len(cells) == 3 and cells[2].strip():
            cell += "<br><small>%s</small>" % md_body._inline(cells[2])
        out.append('  <div%s>%s</div>'
                   % (' class="win"' if is_win else "", cell))
    if win and not seen_win:
        raise SpecBuildError(
            node.line,
            "win=%r names no cell of this verdict — the winner is one of the "
            "labels in the table's second column" % win)
    out.append("</div>")
    return "\n".join(out)


@emitter("callout")
def emit_callout(node, ctx):
    _attrs(node, set(), forbid_id=True)
    lines = _prose_lines(node)
    if not any(ln.strip() for ln in lines):
        _refuse_empty_aside(node)
    return '<div class="%s">\n%s\n</div>' % (
        _classes("callout", node), md_body.fragment("\n".join(lines)))


def _data_lines(node):
    """A leaf block's body as `[(spec_line, text)]`.

    `_prose_lines` joins the runs and loses which line each one was, which is
    exactly what a `chart` refusal needs: "the value in column 2 is not a
    number" is only useful with the line the author reads it on. The refusals
    for a nested fence and for `::: prose` are the same ones `_prose_lines`
    raises, and for the same reasons.
    """
    return [(child.line + i, ln)
            for child in _prose_children(node, "data rows")
            for i, ln in enumerate(child.raw_body)]


@emitter("chart")
def emit_chart(node, ctx):
    """`::: chart {type=bar title="…" unit="…"}` — bars, lines or stacked bars.

    `type` is the one spelling, here and in both references. An earlier draft
    also accepted `kind=`; two spellings of one attr is how a vocabulary and
    the code that reads it start to disagree, and the lockstep test Phase 4
    adds cannot see a synonym that only lives in an emitter.

    There is no default. A chart whose kind is missing is refused, not drawn as
    a bar chart: the two kinds say different things about the same rows (a line
    claims the categories are ordered and the gaps between them are real), and
    guessing which claim the page makes is not this file's to guess.
    """
    a = _attrs(node, {"type", "title", "unit", "labels", "y-title", "x-title"})
    kind = (a.get("type") or "").strip()
    if not kind:
        raise SpecBuildError(
            node.line,
            "`chart` needs type=\"bar\", type=\"line\" or type=\"stacked\" — "
            "there is no default, because a line claims the rows are ordered "
            "and a bar does not")
    if kind not in chart_svg.KINDS:
        raise SpecBuildError(
            node.line, "`chart` type=%r is not one of: %s"
            % (kind, ", ".join(chart_svg.KINDS)))

    labels_attr = a.get("labels", "").strip()
    if "labels" in a and labels_attr not in ("on", "off"):
        raise SpecBuildError(
            node.line, "`chart` labels=%r — labels= is on or off (the default "
            "is on for bars, off for lines)" % labels_attr)
    if kind == "stacked":
        for key in ("labels", "y-title", "x-title"):
            if key in a:
                raise SpecBuildError(
                    node.line,
                    "`chart` type=stacked takes no %s — a stacked chart has no "
                    "value axis: it writes every total and every segment that "
                    "fits, and `unit` names what they count" % key)

    rows = _data_lines(node)
    if not any(ln.strip() for _n, ln in rows):
        raise SpecBuildError(
            node.line,
            "`chart` has no data rows — its body is `label,value` lines or a "
            "pipe table, and an empty chart is a block with nothing to draw")
    labels, series = chart_svg.parse_data(rows, kind)
    if kind == "stacked":
        room = chart_svg.stacked_plot_width(labels, series,
                                            a.get("unit", "").strip())
        if room < chart_svg.MIN_STACK_PLOT:
            raise SpecBuildError(
                node.line,
                "`chart` type=stacked: the totals written past the bars (with "
                "`unit`) leave %d px of room for the bars, and the least a "
                "stacked chart draws is %d — shorten `unit`"
                % (room, chart_svg.MIN_STACK_PLOT))
    if len(series) > chart_svg.MAX_SERIES:
        # Unreachable through `parse_data`, which refuses the wide header at
        # the header's own line. Kept because the bound belongs to the COLOUR
        # vocabulary, not to the table syntax: tokens.css stops at `--s8` and
        # says a ninth series folds into "other" or faceted, never cycles back
        # onto `--s1`. A second series wearing the first one's colour is a
        # chart that lies where the reader cannot check it.
        raise SpecBuildError(
            node.line,
            "`chart` has %d series and the kit has %d series tokens "
            "(--s1..--s8)" % (len(series), chart_svg.MAX_SERIES))
    return chart_svg.figure(kind, labels, series,
                            title=a.get("title", "").strip(),
                            unit=a.get("unit", "").strip(),
                            classes=" ".join(node.classes),
                            ident=node.id or "", lang=ctx.lang,
                            show_labels=({"on": True, "off": False}
                                         .get(labels_attr)),
                            ytitle=a.get("y-title", "").strip(),
                            xtitle=a.get("x-title", "").strip())


@emitter("diagram")
def emit_diagram(node, ctx):
    """`::: diagram {shape=row title="…"}` — boxes and arrows, kit classes.

    `shape` is required and has no default, for `chart`'s reason: the three
    shapes say different things about the same boxes (a `cycle` claims the last
    step feeds the first; a `before-after` claims the two lanes are the same
    thing at two times), and guessing which claim the page makes is not this
    file's to guess.

    The three refusals HERE are the three an author fixes at the fence: a
    missing or unknown shape, and a body with nothing in it. Everything about a
    line of the body — an unknown box name, a self-arrow, an empty label, a
    lane in the wrong shape — is refused by `diagram_layout.parse_body` at the
    line INSIDE the fence, with `SpecSyntaxError`, exactly as `chart` does.
    """
    a = _attrs(node, {"shape", "title", "dir"})
    shape = (a.get("shape") or "").strip()
    if not shape:
        raise SpecBuildError(
            node.line,
            "`diagram` needs shape=\"%s\" — there is no default, because a "
            "`cycle` claims the last box feeds the first and a `row` does not"
            % '" or "'.join(diagram_layout.SHAPES))
    if shape not in diagram_layout.SHAPES:
        raise SpecBuildError(
            node.line, "`diagram` shape=%r is not one of: %s"
            % (shape, ", ".join(diagram_layout.SHAPES)))

    rows = _data_lines(node)
    if not any(ln.strip() for _n, ln in rows):
        raise SpecBuildError(
            node.line,
            "`diagram` has no body — its body is `name: Label` boxes and "
            "`A -> B` arrows, and a diagram with no boxes is a block with "
            "nothing to draw")
    boxes, arrows, titles = diagram_layout.parse_body(rows, shape)
    if not boxes:
        # UNREACHABLE through `parse_body`, which refuses every non-blank line
        # that is not a box, and refuses an arrow naming a box no line
        # declares. Kept because `diagram_layout.layout()` divides by the box
        # count and raises a bare `ValueError` on zero — a type no caller of
        # `build()` catches. Same bargain `emit_chart` keeps with its ninth
        # series: the guard the renderer needs is stated at the layer that
        # holds the fence's line.
        raise SpecBuildError(
            node.line,
            "`diagram` declares no box — an arrow needs two boxes and a "
            "picture needs one")
    if len(boxes) > diagram_layout.MAX_BOXES:
        raise SpecBuildError(
            node.line,
            "diagram has %d boxes, the cap is %d: split it into two figures "
            "— a picture past that is read box by box and not at a glance"
            % (len(boxes), diagram_layout.MAX_BOXES))
    if diagram_layout.SHAPE_ALIASES[shape] == "cycle" and len(boxes) < 2:
        raise SpecBuildError(
            node.line,
            "`diagram` shape=%r has one box — a cycle of one is a box, and "
            "the ring it would be placed on has no second point to turn "
            "around" % shape)
    direction = a.get("dir")
    if direction is not None and direction not in ("lr", "tb"):
        raise SpecBuildError(
            node.line, "`diagram` dir=%r is not `lr` or `tb`" % direction)
    if direction is not None and diagram_layout.SHAPE_ALIASES[shape] != "row":
        raise SpecBuildError(
            node.line, "`diagram` dir= is a `row` attribute — shape=%s places "
                       "its boxes one way only" % shape)
    lay, narrow = diagram_layout.drawings(shape, boxes, arrows, titles,
                                          direction)
    full = diagram_layout.one_row(shape, boxes, arrows, titles, direction)
    return diagram_svg.figure(lay,
                              title=a.get("title", "").strip(),
                              classes=" ".join(node.classes),
                              ident=node.id or "", narrow=narrow, full=full)


# The file types a `figure` embeds, and the MIME type of the raster ones.
FIGURE_RASTER = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg"}
FIGURE_TYPES = (".svg",) + tuple(FIGURE_RASTER)


def _jpeg_size(path):
    """(width, height) of a JPEG from its SOF marker, walking the segments
    before it (APPn, DQT, ...). None when there is no SOF to read."""
    with open(path, "rb") as fh:
        data = fh.read()
    i = 2
    while i + 9 <= len(data) and data[i] == 0xFF:
        marker = data[i + 1]
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            h, w = struct.unpack(">HH", data[i + 5:i + 9])
            return (w, h) if w and h else None
        i += 2 + struct.unpack(">H", data[i + 2:i + 4])[0]
    return None


def _highlighted(img, path, src, value, node):
    """BL-619: `highlight="x,y,w,h"` in the image's own pixels becomes the
    gallery's outline overlay (`gal-hl-layer`, percentages of the image), over
    the picture. The gallery's own `check_highlight`, `highlight_layer` and
    `png_size` decide (numbers, x,y >= 0, w,h > 0, inside the image, a real
    PNG); their `die()` is a SystemExit, carried here as the documented
    refusal like `gallery` does. A JPEG is measured here (`_jpeg_size`)."""
    def refuse(why):
        raise SpecBuildError(
            node.line, "`figure` src=%r highlight=%r was refused: %s"
            % (src, value, why)) from None

    parts = [p.strip() for p in value.split(",")]
    try:
        x, y, w, h = [float(p) for p in parts] if len(parts) == 4 else (None,) * 4
    except ValueError:
        x = None
    if x is None:
        refuse("it must be four numbers x,y,w,h in the image's pixels")
    err = io.StringIO()
    try:
        with contextlib.redirect_stderr(err):
            regions = gallery_items.check_highlight(
                {"x": x, "y": y, "w": w, "h": h}, src)
            with open(path, "rb") as fh:
                is_jpeg = fh.read(2) == b"\xff\xd8"
            size = _jpeg_size(path) if is_jpeg \
                else gallery_items.png_size("/", path, src, "figure")
            if size is None:
                gallery_items.die("row '%s': the JPEG has no readable size"
                                  % src)
            layer = gallery_items.highlight_layer(
                regions, size[0], size[1], src, "figure")
    except SystemExit:
        why = _said(err, "not usable")
        why = why.replace("gallery-items: row '%s': " % src, "", 1)
        refuse(why)
    # The kit class gives the wrapper `position: relative` and the img the
    # width an unhighlighted figure's img gets, so the overlay is exact.
    return '<div class="fig-hl">%s%s</div>' % (img, layer)


def _local_file(node, ctx, attr, value, types, what):
    """`(extension, path)` of a spec-relative file attr, or the refusal: not
    absolute, one of `types` (`what` is the sentence's verb, "a figure embeds"),
    and a file that exists beside the spec."""
    if os.path.isabs(value):
        raise SpecBuildError(
            node.line, "`%s` %s=%r is absolute — write it relative to the "
            "spec, so the spec builds from any checkout"
            % (node.block_type, attr, value))
    ext = os.path.splitext(value)[1].lower()
    if ext not in types:
        raise SpecBuildError(
            node.line, "`%s` %s=%r has type %r; %s %s"
            % (node.block_type, attr, value, ext or "(none)", what,
               ", ".join(types)))
    path = os.path.join(ctx.base_dir, value)
    if not os.path.isfile(path):
        raise SpecBuildError(
            node.line, "`%s` %s=%r: no such file (looked in %s)"
            % (node.block_type, attr, value, ctx.base_dir))
    return ext, path


@emitter("figure")
def emit_figure(node, ctx):
    """`::: figure {#id src="rel/path.svg" title="…"}` — a drawing from a file.

    The third rung of the figure ladder: what neither a closed block (`chart`,
    `diagram`) nor an engine can draw — a hand SVG from aidex:figure-sonnet, a
    screenshot — enters the page here, still on the spec route. An `.svg` is
    INLINED, after `check_artifact.svg_embed_violations` (the owner of the rules;
    no copy lives here) finds nothing to refuse; a `.png`/`.jpg` becomes an
    `<img>` with a data URI and a required `alt`, because a picture of a screen
    says nothing to a reader who cannot see it. `src` is relative to the SPEC,
    for `gallery rows=`'s reason: the same spec must build from anywhere.

    The file is embedded byte for byte. A file that breaks a rule is refused,
    never repaired: a builder that rewrote a colour would ship a drawing its
    author never saw.
    """
    a = _attrs(node, {"src", "title", "alt", "highlight", "zoom", "look",
                      "side"}, required=("src",))
    _no_children(node)
    if "side" in a and id(node) not in ctx.item_figures:
        raise SpecBuildError(
            node.line, "`figure` side=yes pairs two figures of one item; "
            "outside an item every figure shows alone at full width")
    if a.get("zoom", "yes").strip() not in YES_VALUES:
        raise SpecBuildError(
            node.line, "`figure` zoom=%r is not a value (it takes: %s)"
            % (a["zoom"], ", ".join(YES_VALUES)))
    src = a["src"].strip()
    ext, path = _local_file(node, ctx, "src", src, FIGURE_TYPES,
                            "a figure embeds")
    alt = a.get("alt", "").strip()
    cap = ""
    if ext == ".svg":
        if "highlight" in a:
            raise SpecBuildError(
                node.line, "`figure` highlight= is for a png/jpg capture; an "
                "inline SVG is drawn, so outline inside the drawing")
        if alt:
            raise SpecBuildError(
                node.line, "`figure` alt= is for a png/jpg; an inline SVG "
                "carries its own text")
        try:
            with open(path, encoding="utf-8") as fh:
                text = fh.read()
        except (OSError, UnicodeDecodeError) as exc:
            raise SpecBuildError(
                node.line, "`figure` src=%r cannot be read as UTF-8 SVG "
                "text (%s)" % (src, exc)) from None
        why, drawing = check_artifact.svg_embed_sanitize(text)
        if any("not <svg>" in w for w in why):
            raise SpecBuildError(
                node.line, "`figure` src=%r holds no <svg> root element (%s)"
                % (src, "; ".join(why)))
        if why:
            raise SpecBuildError(
                node.line, "`figure` src=%r is refused: %s"
                % (src, "; ".join(why)))
        # `drawing` is the PARSED tree re-serialised, never a slice of the
        # file: what the browser reads is exactly what was checked.
        # BL-511: the kit's `figure svg { width: 100% }` stretched a 360-wide
        # drawing to the whole column (2.5x at 1280, 13 px text read ~32 px).
        # The wrapper is capped at the viewBox width, so the drawing shows at
        # most at the size it was authored and still shrinks at 390. The cap
        # is on the <figure>, never on the drawing, which stays byte for byte.
        vb = check_artifact._svg_attrs(drawing.split(">", 1)[0]).get("viewbox")
        # A viewBox is four numbers or the browser ignores it (and then does
        # not scale the drawing), so anything else gets no cap.
        parts = re.split(r"[\s,]+", (vb or "").strip())
        try:
            vw = float(parts[2]) if len(parts) == 4 else 0.0
        except ValueError:
            vw = 0.0
        if 0 < vw < float("inf"):
            cap = ' style="max-width:%spx"' % (
                "%.2f" % vw).rstrip("0").rstrip(".")
    else:
        if not alt:
            raise SpecBuildError(
                node.line, "`figure` src=%r needs alt=\"…\" — say what the "
                "picture shows for a reader who cannot see it" % src)
        try:
            with open(path, "rb") as fh:
                data = base64.b64encode(fh.read()).decode("ascii")
        except OSError as exc:
            raise SpecBuildError(
                node.line, "`figure` src=%r cannot be read (%s)"
                % (src, exc)) from None
        drawing = '<img src="data:%s;base64,%s" alt="%s">' % (
            FIGURE_RASTER[ext], data, esc(alt))
        if "highlight" in a:
            drawing = _highlighted(drawing, path, src, a["highlight"], node)
    # BL-859: zoom=yes marks the figure for the kit's "Ampliar" viewer, which
    # opens it at full size wherever it sits (an item's lone figure gets the
    # mark from the item anyway); render-probe's raster-shrunk honours it.
    head = "<figure data-viewer" if "zoom" in a else "<figure"
    if node.id:
        head += ' id="%s"' % esc(node.id)
    if node.classes:
        head += ' class="%s"' % esc(" ".join(node.classes))
    out = [head + cap + ">"]
    look = a.get("look", "").strip()
    if look:
        out.append('<p class="gal-look"><strong>%s:</strong> %s</p>'
                   % (esc(gallery_items.LOOK_LABEL[ctx.lang]),
                      md_body._inline(look)))
    out.append(drawing)
    title = a.get("title", "").strip()
    if title:
        out.append("<figcaption>%s</figcaption>" % esc(title))
    out.append("</figure>")
    return "\n".join(out)


# The film types a `video` references. Never inlined: a film as a base64 data
# URI would take a page past any size a browser or a reviewer handles (BL-456).
VIDEO_TYPES = (".mp4", ".webm")
POSTER_TYPES = (".png", ".jpg", ".jpeg", ".webp")


@emitter("video")
def emit_video(node, ctx):
    """`::: video {#id src="films/a.mp4" poster="films/a.jpg" title="…"}` — a local film, by reference.

    `src` is relative to the SPEC (as `figure`'s is) and must exist. The page
    carries a path, never the bytes: with `-o`, the path is rewritten relative
    to the page, so the film plays wherever the page lands next to it.
    """
    a = _attrs(node, {"src", "title", "poster"}, required=("src",))
    _no_children(node)
    src = a["src"].strip()
    ext, path = _local_file(node, ctx, "src", src, VIDEO_TYPES,
                            "a video references")
    def local_href(rel, path):
        href = rel
        if ctx.page:
            href = os.path.relpath(
                path, os.path.dirname(os.path.abspath(ctx.page))).replace(os.sep, "/")
        # A path is not a URL: `#` and `?` would cut the name the browser fetches.
        return urllib.parse.quote(href, safe="/")

    href = local_href(src, path)
    poster = ""
    if a.get("poster", "").strip():
        pst = a["poster"].strip()
        _pext, ppath = _local_file(node, ctx, "poster", pst, POSTER_TYPES,
                                   "a poster is")
        poster = ' poster="%s"' % esc(local_href(pst, ppath))
    head = "<figure"
    if node.id:
        head += ' id="%s"' % esc(node.id)
    head += ' class="%s">' % esc(" ".join(["video"] + list(node.classes)))
    out = [head, '<video controls preload="metadata"%s src="%s"></video>'
           % (poster, esc(href))]
    title = a.get("title", "").strip()
    if title:
        out.append("<figcaption>%s</figcaption>" % esc(title))
    out.append("</figure>")
    return "\n".join(out)


@emitter("graph")
def emit_graph(node, ctx):
    """`::: graph {title="…"}` — a DOT body, laid out by Graphviz, kit classes.

    Rung 2 of the figure ladder: boxes and edges whose layout `diagram` cannot
    express (a star, a layered mapping, labelled edges, two edge kinds,
    containment). Everything about the DOT and its SVG is `graph_svg.py`'s;
    here are the refusals that name the fence's line — an empty body, no `dot`
    on PATH (with the install line), and Graphviz's own error, which carries
    the spec line of the DOT line it names.
    """
    a = _attrs(node, {"title"})
    rows = _data_lines(node)
    if not any(ln.strip() for _n, ln in rows):
        raise SpecBuildError(
            node.line,
            "`graph` has no body — its body is a DOT graph (`digraph { a -> b "
            "}`), and a graph with nothing in it is a block with nothing to "
            "draw")
    try:
        svg, version = graph_svg.render("\n".join(ln for _n, ln in rows),
                                        first_line=rows[0][0])
    except graph_svg.GraphError as exc:
        raise SpecBuildError(node.line, "`graph`: %s" % exc) from None
    return graph_svg.figure(svg, version, title=a.get("title", "").strip(),
                            classes=" ".join(node.classes),
                            ident=node.id or "")


@emitter("note")
def emit_note(node, ctx):
    # `note` takes `.warn`: components.css styles `.note.warn` and nothing else
    # about a note, so the class list is the whole vocabulary here.
    #
    # A note may nest a note (or a callout), in the position it was written. One
    # sampled page closes an aside with
    # a second, quieter one inside it; the alternative spellings both lie about
    # the page — two siblings say the second aside qualifies the prose around
    # it rather than the first, and folding them into one says the author wrote
    # one frame where they drew two.
    _attrs(node, set(), forbid_id=True)
    segments = _segments(node, ASIDES)
    if not any(kind == "block" or any(ln.strip() for ln in payload)
               for kind, payload in segments):
        _refuse_empty_aside(node)
    parts = []
    for kind, payload in segments:
        if kind == "block":
            parts.append(emit_node(payload, ctx, parent="note"))
        else:
            parts.extend(md_body.blocks("\n".join(payload)))
    # `_unwrap_p` still fires on the one-paragraph note the corpus writes as
    # bare text inside the div; a note holding a nested one ends in `</div>`,
    # so it cannot match and is not unwrapped.
    return '<div class="%s">%s</div>' % (
        _classes("note", node), _unwrap_p("\n".join(parts)))


# --- the walk ----------------------------------------------------------------
def _check_parent(node, parent):
    """Refuse a block whose PARENTS entry does not list where it was written.

    Every entry exists because check_artifact.py's consult-shape rules have
    something to say about that placement: an item outside a block, a block
    inside a block, a masthead that is not the page's opening.
    """
    allowed = PARENTS.get(node.block_type)
    if allowed is None or parent in allowed:
        return
    where = ", ".join("the document" if p is None else "`%s`" % p
                      for p in allowed)
    raise SpecBuildError(
        node.line,
        "`%s` may only appear in %s, not in %s"
        % (node.block_type, where,
           "the document" if parent is None else "`%s`" % parent))


def emit_node(node, ctx, parent=None):
    if node.block_type not in EMITTERS:
        hint = INLINE_HINT.get(node.block_type)
        if hint:
            raise SpecBuildError(
                node.line, "`%s` is not a block: %s" % (node.block_type, hint))
        raise SpecBuildError(
            node.line,
            "unknown block type %r (known: %s)"
            % (node.block_type, ", ".join(sorted(EMITTERS))))
    _check_parent(node, parent)
    try:
        html = EMITTERS[node.block_type](node, ctx)
    except md_body.ListTooDeep as exc:
        raise SpecBuildError(node.line, str(exc))
    # LOOP-006 decision 3: a block the page contract fails as mixed content (a
    # paragraph with `contract_defects.FACTS_MIN` code tokens or clauses, file
    # paths listed in a sentence, prose in a code block) is refused here, by
    # contract_defects' own rule run on what this block EMITS — after the
    # promotions (a one-paragraph note unwrapped, an item's first paragraph
    # made its <h3>) — so the builder refuses exactly what the check fails on
    # the built page. A child is emitted, and refused, before its parent.
    found = contract_defects.check_mixed_content_types("", html)
    if found:
        raise SpecBuildError(_offending_line(node, html, found[0][1]),
                             "mixed-content-types: %s" % found[0][2])
    return html


def _offending_line(node, html, html_line):
    """The spec line of the paragraph behind a mixed-content finding.

    The finding names a line of the EMITTED html; the element it points at
    opens there, each rendered block starting its own line (a wrapper's
    opening tag may precede the first). Each blank-line-separated run of the
    node's own prose (the node itself when it is prose, else its prose
    children; a code fence is never split) is rendered alone, and the first
    whose rendering sits there — first line on that html line, the rest
    right after it — is the offender. None matches (a promoted block, a finding in
    an emitter's own markup): the block's line.
    """
    lines = html.split("\n")[html_line - 1:]
    target, after = lines[0], "\n".join(lines[1:])
    runs = [node] if node.block_type == "prose" else [
        c for c in node.children if c.block_type == "prose"]
    for run in runs:
        start, chunk, fence = 0, [], None
        for i, ln in enumerate(run.raw_body + [""]):
            before, fence = fence, md_body.fence_state(ln, fence)
            if not ln.strip() and before is None and fence is None:
                # The whole rendering must sit there: its first line on the
                # finding's line, the rest right after it. A first line alone
                # is ambiguous — `<pre><code>ls -la` opens two code blocks.
                first, _, rest = md_body.fragment(
                    "\n".join(chunk)).partition("\n")
                if chunk and first.strip() and first.strip() in target \
                        and after.startswith(rest):
                    return run.line + start
                chunk = []
                continue
            if not chunk:
                start = i
            chunk.append(ln)
    return node.line


def emit_children(node, ctx):
    """The children of a block that HOLDS blocks — `group` today.

    A blank prose run between two fences is dropped: the grammar makes it a
    node (a blank line is a content line) and an empty `<p>` on the page is not
    what it meant.
    """
    out = []
    for child in node.children:
        if _blank_prose(child):
            continue
        out.append(emit_node(child, ctx, node.block_type))
    return out


def _blank_prose(node):
    """A BLANK implicit prose run — the node a blank line between two fences
    makes, dropped because an empty `<p>` is not what it meant.

    An authored `::: prose` fence is never one of these, however empty it looks:
    its body lives in a child, so `text` is "" for a fence that may hold three
    paragraphs. Reading it as a blank run is how that body left the page
    silently, which is the one outcome `_refuse_prose_fence` exists to prevent.
    """
    return (node.block_type == "prose" and not node.authored
            and not node.text.strip())


def _walk(nodes):
    for node in nodes:
        yield node
        for sub in _walk(node.children):
            yield sub


# `Q1 · title`, `Q1: title`, `Q1 - title`, `Q1 — title`, `Q1. title`: a prefix
# that is the item's own id plus a separator. Stripping it loses nothing (the
# composer writes the id back); a title that merely starts with the id (`Q1
# pick`, `Q1?`) is not provably that prefix and stays refused by emit_item.
_ID_SEPARATOR = re.compile(r"\s*(?:·|:|-|—|\.)\s+")


def clean_item_title(ident, title):
    """`title` without its own `Q1 · ` id prefix; unchanged when it has none
    (or nothing would be left). The one reader of that rule: `_autofix` and the
    verbs' ledger rows both call it, so a row names what the page shows."""
    if not (ident and contract_defects.title_repeats_id(ident, title)
            and title.strip().casefold().startswith(ident.casefold())):
        return title
    rest = title.strip()[len(ident):]
    m = _ID_SEPARATOR.match(rest)
    if m and rest[m.end():].strip():
        return rest[m.end():].strip()
    return title


def _autofix(tree, lang):
    """Mechanical, lossless spec repairs, each announced on stderr.

    The checks that would refuse these (`title_repeats_id`, the section attr
    list, check_artifact's `consult` general-notes rule) are untouched: this
    only rewrites the spec tree so that the builder, not the author, does the
    mechanical part.
    """
    for node in _walk(tree):
        if node.block_type == "item" and node.id:
            title = node.attrs.get("title", "")
            fixed = clean_item_title(node.id, title)
            if fixed != title:
                node.attrs["title"] = fixed
                sys.stderr.write(
                    "spec_build: line %d: dropped the id prefix from the "
                    "`item` title %r (the composer prefixes the id already)\n"
                    % (node.line, title))
        elif (node.block_type == "section" and "title" in node.attrs
              and "heading" not in node.attrs):
            node.attrs["heading"] = node.attrs.pop("title")
            sys.stderr.write(
                "spec_build: line %d: read `section` title= as heading= (write "
                "heading=\"…\" next time)\n" % node.line)
    items = [n for n in _walk(tree) if n.block_type == "item"]
    if items and not any(n.block_type == "notes" for n in _walk(tree)):
        notes = BlockNode(0, "notes",
                          attrs={"title": NOTES_TITLE.get(lang, NOTES_TITLE["es"])})
        # The notes close the question set: right after the last top-level
        # block that carries an item or a gallery (reference sections may follow).
        last = -1
        for i, top in enumerate(tree):
            if any(n.block_type in ("item", "gallery") for n in _walk([top])):
                last = i
        tree.insert(last + 1, notes)
        sys.stderr.write(
            "spec_build: added the general-notes block (a consultation page "
            "carries one; write `::: notes {title=\"…\"}` to name it yourself)\n")


NOTES_TITLE = {"es": "Notas generales", "en": "General notes"}


def _refuse_missing_visual(tree):
    """A consultation masthead declares a visual (check_artifact `consult`
    checks the page; the reason is content, so the spec is refused, not fixed).
    A figure block or a gallery puts a drawing on the page; without one, only
    `visual="none: <why>"` satisfies the check."""
    nodes = list(_walk(tree))
    if not any(n.block_type == "item" for n in nodes):
        return
    mast = next((n for n in nodes if n.block_type == "masthead"), None)
    if mast is None or any(n.block_type in FIGURE_BLOCKS + ("gallery",)
                           for n in nodes):
        return
    visual = mast.attrs.get("visual", "").strip()
    if visual.lower().startswith("none:"):
        return
    raise SpecBuildError(
        mast.line, "a consultation masthead needs visual=…: write "
        "visual=\"none: <why there is nothing to draw>\", or add the figure "
        "block (`figure`, `chart`, `graph`, `diagram`, `video` or `gallery`)"
        + (" — visual=%r names a figure but the spec has no such block"
           % visual if visual else ""))


def refuse_missing_visual(spec_text):
    """`_refuse_missing_visual` for a caller that holds the text (the CLI, the
    verbs' pre-check)."""
    _refuse_missing_visual(parse(spec_text))


def _refuse_item_id_collisions(tree):
    """Refuse an item id that another block of the spec also carries.

    composer.js gives every consult item `id = data-id` at run time (:471)
    while a group or section keeps its own `id`, so a shared value leaves two
    elements with one id and the rail link lands on the first (LOOP-006
    group-item-id-collision). The source shows no duplicate, so no check on the
    page can see it before the composer runs; the spec is where it is written.
    """
    first, folded = {}, {}
    for node in _walk(tree):
        ident = node.id or ("notes" if node.block_type == "notes" else "")
        if not ident:
            continue
        prev = first.setdefault(ident, node)
        if prev is not node and ("item" in (prev.block_type, node.block_type)
                                 or "notes" in (prev.block_type, node.block_type)):
            raise SpecBuildError(
                node.line, "id #%s is taken by the `%s` at line %d and again by "
                "this `%s`: the composer gives every item its id at run time, so "
                "the two collide on the page — rename one"
                % (ident, prev.block_type, prev.line, node.block_type))
        if node.block_type in ("item", "notes"):
            kin = folded.setdefault(ident.lower(), node)
            if kin is not node and (kin.id or "notes") != ident:
                raise SpecBuildError(
                    node.line, "id #%s differs only by case from #%s (the `%s` "
                    "at line %d): the reply names items by id, and a reader "
                    "or a verdict cannot tell Q1 from q1 apart — rename one"
                    % (ident, kin.id or "notes", kin.block_type, kin.line))


# What makes a page a consultation: an item, the general-notes item, or a
# gallery row. All three carry a reply surface, and the kit chrome the reader
# needs to ANSWER — the two copy bars — is injected here rather than written by
# an author, exactly as the template says ("they arrive by wrapping, so a page
# cannot ship without them and an author cannot get them wrong").
ANSWERABLE = ("item", "notes", "gallery")


def spec_lang(spec_text):
    """The page's OWN language, from the masthead's `lang=`; "" when unset.

    The language is a property of the page, not of the command that builds it.
    Two of the 30 sampled pages are written in English; with the language fixed
    at the CLI's `es` default they built into `<html lang="es">` over an English
    body, which `check_artifact`'s `lang` rule fails (BL-279) — on pages whose
    originals pass. No spec could clear that, because no spec could say it.

    The declaration WINS over the `lang=` argument and over `--lang`: one owner
    per fact. The argument is the default for a spec that stays silent.
    """
    for node in parse(spec_text):
        if node.block_type == "masthead":
            value = node.attrs.get("lang", "").strip()
            if value and value not in LANGS:
                raise SpecBuildError(
                    node.line, "`masthead` lang=%r is not one of %s"
                    % (value, ", ".join(LANGS)))
            if value:
                return value
    return ""


def _refuse_links(spec_text):
    """Refuse a `[text](target)` whose target is not a relative path, a
    `#fragment` or `https:`, naming the spec line it is on.

    `md_body._inline` is the owner of what becomes an `<a>`; this only reads its
    verdict (`md_body.refused_links`) line by line, outside ``` / ~~~ fences,
    so the author gets a line number instead of a literal link on the page.
    """
    fence = None
    for n, ln in enumerate(spec_text.split("\n"), 1):
        before, fence = fence, md_body.fence_state(ln, fence)
        if before is not None or fence is not None:
            continue
        for target in md_body.refused_links(ln):
            raise SpecBuildError(
                n, "link target %r is refused: a spec links only to a "
                "relative path, a #fragment, https:, http: or mailto: "
                "(javascript:, data:, file:, every other scheme and a "
                "backslash escape in the target are refused)" % target)


# An HTML entity the author typed. Text is escaped for the page once, at build
# time, so `&quot;` would reach the reader as the six characters `&quot;`
# (echo_lab_ws 84edd64, a group heading). A bare `&` (R&D, Q&A) is not one.
ENTITY = re.compile(r"&(?:[A-Za-z][A-Za-z0-9]*|#[0-9]+|#[xX][0-9A-Fa-f]+);")


def _refuse_entities(spec_text):
    """Refuse an HTML entity in an attr value or in prose, naming its line and
    what to write instead; code spans and code fences are code and keep it."""
    fence = None
    for n, ln in enumerate(spec_text.split("\n"), 1):
        before, fence = fence, md_body.fence_state(ln, fence)
        if before is not None or fence is not None:
            continue
        m = next((e for e in ENTITY.finditer(md_body.CODE.sub(" ", ln))
                  if htmllib.unescape(e.group(0)) != e.group(0)), None)
        if m:
            char = htmllib.unescape(m.group(0))
            in_attr = ln.lstrip().startswith(":::")
            instead = "\\\"" if in_attr and char == '"' else char
            raise SpecBuildError(
                n, "HTML entity %r is refused: the spec is escaped for the "
                "page once, so the reader would see %r literally. Write `%s` "
                "instead%s" % (m.group(0), m.group(0), instead,
                               " (inside a quoted attr)" if in_attr else ""))


def _refuse_span_tones(spec_text):
    """Refuse a `[x]{.pill .tone}` / `{.chip .tone}` span with a malformed or
    unknown tone, naming its line (the tones are `md_body.SPAN_TONES`)."""
    fence = None
    for n, ln in enumerate(spec_text.split("\n"), 1):
        before, fence = fence, md_body.fence_state(ln, fence)
        if before is not None or fence is not None:
            continue
        for kind, tone in md_body.bad_spans(ln):
            raise SpecBuildError(
                n, "%s tone %r is not one the kit knows: use one of %s"
                % (kind, tone, ", ".join(sorted(md_body.SPAN_TONES))))


# The classes a block fence may carry: `note {.warn}`, `callout {.warn}` and a
# `section {.wide}` are the ones the corpus and the kit use; any other class
# reaches the page unstyled (and a typo of `warn` silently drops the emphasis).
BLOCK_CLASSES = ("warn", "wide")


def _refuse_block_classes(tree):
    for node in _walk(tree):
        for c in node.classes:
            if c not in BLOCK_CLASSES:
                raise SpecBuildError(
                    node.line, "`%s` class %r is not one a block takes (it "
                    "takes: %s)" % (node.block_type, "." + c,
                                    ", ".join("." + k for k in BLOCK_CLASSES)))


def _backtick_chunks(spec_text):
    """(first line number, text) of each unit `md_body._inline` will see.

    A paragraph or list item is joined across its wrapped lines before the
    renderer pairs backticks, so a code span may wrap; the check has to pair
    them over the same unit. A chunk ends where `_blocks` splits: a blank line,
    a `:::` line, a list marker, a heading, a table row. ``` / ~~~ fences are
    skipped; a trailing `\\r` is dropped so a CRLF fence still closes.
    """
    fence, start, buf = None, 0, []
    for n, ln in enumerate(spec_text.split("\n"), 1):
        ln = ln.rstrip("\r")
        before, fence = fence, md_body.fence_state(ln, fence)
        in_fence = before is not None or fence is not None
        in_item = bool(buf) and bool(md_body.MARKER.match(buf[0]))
        indent = len(ln) - len(ln.lstrip())
        base = len(buf[0]) - len(buf[0].lstrip()) if in_item else 0
        # `_blocks`: a heading ends a list item on its stripped text but a
        # paragraph only on the raw line; a `:::` line is the tokenizer's, read
        # at column 0 only.
        alone = (spec_parser.OPEN.match(ln) or spec_parser.CLOSE.match(ln)
                 or ln.lstrip().startswith("|")
                 or md_body.HEADING.match(ln.lstrip() if in_item else ln))
        # A marker deeper than the item's own continues it, unless it opens a
        # sub-list: ordered only when it counts from 1.
        wrapped = (in_item and md_body.ORDERED.match(ln) and indent > base
                   and not re.match(r"\s*1[.)]", ln))
        # An unindented line under a list item is a new paragraph, not its
        # continuation (`_blocks`).
        new_unit = (in_fence or not ln.strip() or alone
                    or (md_body.MARKER.match(ln) and not wrapped)
                    or (in_item and not ln[:1].isspace()))
        if new_unit and buf:
            yield start, "\n".join(buf)
            buf = []
        if in_fence or not ln.strip():
            continue
        if alone:
            yield n, ln
            continue
        if not buf:
            start = n
        buf.append(ln)
    if buf:
        yield start, "\n".join(buf)


def _refuse_literal_backticks(spec_text):
    """Refuse a backtick that would reach the reader raw, naming its line.

    `md_body` turns `` \\` `` into a plain backtick and leaves a backtick with no
    partner as it is, so both ship as a literal backtick in prose (CNT-2), and
    an author who escapes them is writing a shell-heredoc habit, not markdown.
    Real code spans (paired over the whole wrapped paragraph or item) and
    fenced code are code: a backslash-backtick there is content and stays legal.
    """
    blank = lambda m: re.sub(r"[^\n]", " ", m.group(0))
    fences = ("fences open with exactly three backticks or tildes at the "
              "start of the line: a four-backtick fence or a BOM before it is "
              "prose")
    for start, chunk in _backtick_chunks(spec_text):
        rest = md_body.CODE.sub(blank, chunk)
        for m in md_body.ESCAPE.finditer(rest):
            if m.group(1) == "`":
                n = start + rest[:m.start()].count("\n")
                raise SpecBuildError(
                    n, "an escaped backtick (backslash then backtick) shows "
                    "the reader a raw backtick: write `x` for code, and a "
                    "literal backtick belongs inside a code span; %s; found "
                    "in %r" % (fences, chunk.split("\n")[n - start].strip()[:80]))
        bare = md_body.ESCAPE.sub("  ", rest)
        k = bare.find("`")
        if k >= 0:
            n = start + bare[:k].count("\n")
            raise SpecBuildError(
                n, "an unmatched backtick shows the reader a raw backtick: "
                "close the code span (`x`), or leave the backtick out; %s; "
                "found in %r" % (fences, chunk.split("\n")[n - start].strip()[:80]))


# Leaf blocks whose body never goes through `md_body._inline`.
_RAW_LABEL_BLOCKS = ("chart", "diagram", "graph")


def _refuse_stray_syntax(spec_text, tree):
    """Refuse prose that would reach the reader as raw spec or markdown syntax
    (CNT-1, CNT-2), naming its line: an indented `:::` line, a literal `{#`,
    and a `**` that bolds nothing (code spans and ``` / ~~~ fences are exempt).

    The tokenizer reads an indented `:::` as content on purpose (a `:::` in an
    indented list item must not open a block), so it shows as text; the author
    who indented a fence meant a block, and gets the line instead. Chart and
    diagram labels are drawn as SVG text, never as markdown, so any `**` there
    is raw; a graph body is DOT source and is not read at all.
    """
    raw_lines = set()
    for node in _walk(tree):
        if node.block_type not in _RAW_LABEL_BLOCKS:
            continue
        for child in node.children:
            for i, ln in enumerate(child.raw_body):
                raw_lines.add(child.line + i)
                if "**" in ln and node.block_type != "graph":
                    raise SpecBuildError(
                        child.line + i, "`%s` labels take no markdown, so `**` "
                        "would be drawn raw: write the label without it; found "
                        "in %r" % (node.block_type, ln.strip()[:80]))
    blank = lambda m: re.sub(r"[^\n]", " ", m.group(0))
    for start, chunk in _backtick_chunks(spec_text):
        if start in raw_lines:
            continue
        if spec_parser.OPEN.match(chunk) or spec_parser.CLOSE.match(chunk):
            continue
        rest = md_body.CODE.sub(blank, chunk)
        lines = rest.split("\n")
        for i, ln in enumerate(lines):
            if ln[:1] in (" ", "\t") and ln.lstrip().startswith(":::"):
                raise SpecBuildError(
                    start + i, "an indented `:::` line is prose, not a fence, "
                    "and would show as literal `:::` on the page: a fence line "
                    "starts at column 0 (a nested block is written flush "
                    "left); found %r" % ln.strip()[:80])
        k = rest.find("{#")
        if k >= 0:
            n = start + rest[:k].count("\n")
            raise SpecBuildError(
                n, "a literal `{#` in prose shows the reader spec syntax: an id "
                "is written on a fence (`::: item {#Q1 ...}`), so drop it from "
                "the text or put it in a code span; found in %r"
                % lines[n - start].strip()[:80])
        # A table row is rendered cell by cell, a paragraph as one wrapped unit.
        units = (md_body._cells(rest) if rest.lstrip().startswith("|")
                 else [" ".join(lines)])
        for unit in units:
            html = md_body._inline(unit)
            html = re.sub(r"<[^>]*>", "", re.sub(r"<code>.*?</code>", "", html))
            if "**" not in html:
                continue
            # BOLD pairs from the left, so the unpaired marker is the last one.
            masked = md_body.BOLD.sub(blank, rest.replace("\n", " "))
            k = masked.rfind("**")
            n = start + (rest[:k].count("\n") if k >= 0 else 0)
            if k < 0 or "**" not in lines[n - start]:
                n = start + next((i for i, ln in enumerate(lines) if "**" in ln), 0)
            raise SpecBuildError(
                n, "a `**` that closes nothing shows the reader a raw `**`: "
                "close the bold (`**x**`), leave the marker out, or write a "
                "literal one in a code span (`2**10` between backticks); found "
                "in %r" % lines[n - start].strip()[:80])


def _refuse_title_links(tree):
    """A `[x](y)` in `title=` is refused: the title also reaches the rail and a
    decided item's <summary> as `data-title`, raw, where no link is rendered."""
    for node in _walk(tree):
        title = node.attrs.get("title", "")
        if md_body.LINK.search(md_body.CODE.sub(" ", title)):
            raise SpecBuildError(
                node.line, "`%s` title= holds a link, %r: the title is also the "
                "rail entry and shows there as raw text. Put the link in the "
                "body" % (node.block_type, title))


def build(spec_text, lang=None, base_dir=".", page=None, warnings=None):
    """The spec as an artifact-kit page BODY (no doctype, no head).

    Deterministic: same text in, byte-identical HTML out. Wrapping the body into
    a document is `wrap-report.sh`'s job and is where the build stamp lives.
    `warnings`, when a list, collects (check, spec line, message) tuples the
    CLI prints as `WARN [check]` lines; the build itself never prints them.
    """
    lang = spec_lang(spec_text) or lang or "es"
    ctx = BuildContext(lang=lang, base_dir=base_dir, page=page,
                       warnings=warnings)
    tree = parse(spec_text, warnings=ctx.warnings)
    ctx.tree = tree
    _autofix(tree, lang)
    _refuse_links(spec_text)
    _refuse_entities(spec_text)
    _refuse_span_tones(spec_text)
    _refuse_block_classes(tree)
    _refuse_literal_backticks(spec_text)
    _refuse_stray_syntax(spec_text, tree)
    _refuse_title_links(tree)
    _refuse_item_id_collisions(tree)
    answerable = any(n.block_type in ANSWERABLE for n in _walk(tree))
    mastheads = [n for n in tree if n.block_type == "masthead"]
    if len(mastheads) > 1:
        raise SpecBuildError(
            mastheads[1].line, "second masthead: a page has exactly one "
            "(the first is at line %d)" % mastheads[0].line)

    head = []
    for node in tree:
        if node.block_type == "masthead":
            if node.attrs.get("profile", "").strip():
                head.append('<meta name="consult-profile" content="%s">'
                            % esc(node.attrs["profile"].strip()))
            # title-work-id (contract_defects) reads it: the tab names the work.
            if node.attrs.get("work-id", "").strip():
                head.append('<meta name="work-id" content="%s">'
                            % esc(node.attrs["work-id"].strip()))
                reply_url = configured_reply_url()
                if reply_url:
                    head.append('<meta name="reply-url" content="%s">'
                                % esc(reply_url))
                    session = building_session_name()
                    if session:
                        head.append('<meta name="reply-session" content="%s">'
                                    % esc(session))
            visual = node.attrs.get("visual", "").strip()
            if visual:
                head.append('<meta name="consult-visual" content="%s">'
                            % esc(visual))
            # BL-533: the ids a new round took OFF the page, recorded so the
            # id-stability check can tell a declared drop from a lost item.
            gone = node.attrs.get("dropped-ids", "").split()
            live = [i for i in gone if any(n.id == i for n in _walk(tree))]
            if live:
                raise SpecBuildError(
                    node.line, "`masthead` dropped-ids lists %s, still in the "
                    "spec: a dropped id is one the page no longer carries (an "
                    "item that stays takes dropped=\"reason\" instead)"
                    % ", ".join(live))
            if gone:
                head.append('<meta name="consult-dropped" content="%s">'
                            % esc(" ".join(gone)))
            # BL-611: ids that stay with a reworded title, so the id-stability
            # check reads the new title as a decision, not a moved claim.
            reworded = node.attrs.get("retitled-ids", "").split()
            absent = [i for i in reworded
                      if not any(n.id == i for n in _walk(tree))]
            if absent:
                raise SpecBuildError(
                    node.line, "`masthead` retitled-ids lists %s, not in the "
                    "spec: a retitled id stays on the page with a new title"
                    % ", ".join(absent))
            if reworded:
                head.append('<meta name="consult-retitled" content="%s">'
                            % esc(" ".join(reworded)))

    body = [emit_node(n, ctx) for n in tree if not _blank_prose(n)]

    # check_artifact's masthead rule reads this: a page built WITH a masthead must
    # keep exactly one. A spec without one (a fragment, or a page titled by --title)
    # carries no stamp, so its page is held to nothing it never had.
    if mastheads:
        head.append('<meta name="spec-built" content="1">')
    out = list(head)
    out.append('<div class="page">')
    out.append('<main class="main">')
    out.extend(body)
    if answerable:
        out.append('<div class="endbar">')
        out.append('  <button type="button" id="consult-copy-end">%s</button>'
                   % esc(ctx.s["copy"]))
        out.append('  <span class="consult-status" id="consult-status-end"></span>')
        out.append("</div>")
    out.append("</main>")
    out.append('<aside class="rail">')
    out.append('  <p class="railhead">%s</p>' % esc(md_body.railhead(ctx.lang)))
    out.append('  <nav class="raillist" id="raillist"></nav>')
    if answerable:
        out.append('  <div class="consult-bar">')
        out.append('    <button type="button" id="consult-copy">%s</button>'
                   % esc(ctx.s["copy"]))
        out.append('    <span class="consult-status" id="consult-status"></span>')
        out.append("  </div>")
    out.append("</aside>")
    out.append("</div>")
    page = "\n".join(out) + "\n"
    # A masthead that DECLARES lang= over a body written in the other language is
    # a mixed page the contract's `lang` rule would fail. Refused here with the
    # checker's own stopword reading, at a lower floor (3 foreign hits, no
    # native ones to speak of): a short spec is below the checker's 10, and the
    # mixed page it builds is still mixed. A silent masthead follows the profile.
    declared = spec_lang(spec_text)
    if declared:
        # The AUTHOR's words: the page's chrome is already in the declared
        # language and would answer for a body that is not.
        prose = re.sub(r"(?ms)^(```|~~~).*?^\1", " ", spec_text)
        # data blocks quote data (commit subjects, commands), not prose
        prose = re.sub(r"(?ms)^:::\s*(ledger|verdict|%s)\b.*?^:::\s*$"
                       % "|".join(FIGURE_BLOCKS), " ", prose)
        prose = md_body.CODE.sub(" ", prose)
        prose = re.sub(r"https?://\S+", " ", prose)
        # an attribute brace keeps only its quoted values (titles are prose);
        # its keys and bare values (`lang=es`) are syntax
        prose = re.sub(r"\{[^}\n]*\}",
                       lambda m: " ".join(re.findall(r'"([^"]*)"', m.group(0))),
                       prose)
        words = check_artifact.WORD_RE_LANG.findall(prose.lower())
        es = sum(1 for w in words if w in check_artifact.SPANISH_STOPWORDS)
        en = sum(1 for w in words if w in check_artifact.ENGLISH_STOPWORDS)
        own, other = (es, en) if declared == "es" else (en, es)
        if other >= 3 and other >= check_artifact.LANG_RATIO * own:
            node = next(n for n in tree if n.block_type == "masthead"
                        and n.attrs.get("lang"))
            raise SpecBuildError(
                node.line, "`masthead` lang=%s but the body reads %s (%d Spanish "
                "vs %d English stopwords): a mixed-language page. Write the body "
                "in the declared language, or declare the one it is written in"
                % (declared, "en" if declared == "es" else "es", es, en))
    return page


REPLY_URL_OK = re.compile(r"^[a-z][a-z0-9+.-]*://[A-Za-z0-9._~/-]*\Z")


def configured_reply_url():
    """The URL the page's "send to the session" button opens, or "".

    `AIDEX_REPLY_URL` when set and non-empty, else the first line of
    `${XDG_CONFIG_HOME:-$HOME/.config}/aidex/reply-url`. A value outside
    REPLY_URL_OK (no query, no quotes: it lands in an attribute and the page
    appends its own parameters) is dropped with one warning on stderr."""
    url = os.environ.get("AIDEX_REPLY_URL", "")
    if not url:
        base = os.environ.get("XDG_CONFIG_HOME") or os.path.join(
            os.path.expanduser("~"), ".config")
        try:
            with open(os.path.join(base, "aidex", "reply-url"),
                      encoding="utf-8") as fh:
                url = fh.readline().strip()
        except OSError:
            return ""
        except UnicodeDecodeError:
            print("warning: reply-url ignored: the config file is not UTF-8",
                  file=sys.stderr)
            return ""
    if url and not REPLY_URL_OK.match(url):
        print("warning: reply-url ignored: %r is not scheme://path with only "
              "[A-Za-z0-9._~/-] after it" % url, file=sys.stderr)
        return ""
    return url


def building_session_name():
    """The name of the Claude Code session running this build, or "".

    BL-996: the reply handler finds a page's session by its work id, but a
    personal session is named "<project>: <topic>" while its page's work id is
    a BL id or another topic. The session's own record,
    `${CLAUDE_CONFIG_DIR:-~/.claude}/sessions/<CLAUDE_PID>.json`, names it."""
    pid = os.environ.get("CLAUDE_PID", "")
    if not pid.isdigit():
        return ""
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(
        os.path.expanduser("~"), ".claude")
    try:
        with open(os.path.join(base, "sessions", pid + ".json"),
                  encoding="utf-8") as fh:
            name = json.load(fh).get("name")
    except (OSError, ValueError, AttributeError):
        return ""
    return name.strip() if isinstance(name, str) else ""


def with_work_id(wid, title):
    """`<id> · <title>` when the masthead names a work id the title does not
    already start with: the id goes first because tabs truncate."""
    return ("%s · %s" % (wid, title) if wid and not contract_defects.id_leads(wid, title)
            else title)


def page_title(spec_text):
    """The title the wrap puts in `<title>`: the masthead's, prefixed with its
    work-id, or "" when there is no masthead to take it from."""
    for node in parse(spec_text):
        if node.block_type == "masthead":
            wid = node.attrs.get("work-id", "").strip()
            if node.attrs.get("title", "").strip():
                return with_work_id(wid, node.attrs["title"].strip())
            # `_segments`, the same walk `emit_masthead` uses, and NOT
            # `_prose_lines`: a masthead may nest an aside, and `_prose_lines`
            # refuses one. This is the CLI's own reader of the masthead body,
            # it runs before the wrap, and the two must agree about what a
            # masthead may hold — while they did not, `spec_build.py <spec>`
            # refused with "`masthead` cannot contain a `note` block" a page
            # that `build()` had just produced without complaint.
            for kind, payload in _segments(node, ASIDES):
                if kind != "prose":
                    continue
                for ln, outside in _unfenced(payload):
                    if outside and ln.startswith("# "):
                        return with_work_id(wid, ln[2:].strip())
    return ""


def resolve_lang(spec_text, lang, out):
    """The page's language: the masthead's `lang=`, else `lang` (the caller's
    flag), else the language of the project profile found from where `out`
    lands, else es. The builder CLI and the spec verbs share it, so a verb
    rebuild never answers differently from `spec_build.py -o` (M3, case 75)."""
    # Only the primary subtag, as lang-follows-profile compares it.
    profile = (wrap_report.profile_language(wrap_report.find_context_dir(
        os.path.dirname(os.path.abspath(out)) if out else os.getcwd()))
        or "").split("-")[0].lower()
    return spec_lang(spec_text) or lang or profile or "es"


def hand_edit_defect(out, spec=None):
    """A message when the built page at `out` differs from what the last wrap
    landed (the `.aidex-artifact-prev/<page>` baseline), else None. A rebuild
    over it would silently overwrite the hand edit (M3, case 51; P3 2026-10-10).
    No page or no baseline (a page that predates baselines) is nothing to
    compare. The message names the page, a short diff summary and both exits:
    the change into the spec, or `--discard-hand-edit` on purpose."""
    baseline = wrap_report._baseline_path(out)
    try:
        with open(out, "rb") as fh:
            page = fh.read()
        with open(baseline, "rb") as fh:
            built = fh.read()
    except OSError:
        return None
    if page == built:
        return None
    had = built.decode("utf-8", "replace").splitlines()
    has = page.decode("utf-8", "replace").splitlines()
    first = next((i for i, (x, y) in enumerate(zip(had, has)) if x != y),
                 min(len(had), len(has)))
    changed = sum(1 for x, y in zip(had, has) if x != y) + abs(len(had) - len(has))
    shown = (has[first] if first < len(has) else "(line removed)").strip()[:100]
    spec_arg = shlex.quote(spec) if spec else "<spec.md>"
    return ("%s differs from %s, what the last build wrote: it was hand-edited "
            "(%d line%s changed; first at line %d: %s). The page is an output: "
            "move the change into the spec (or use the `add-item` / `decide` / "
            "`new-round` verbs) and rebuild; to overwrite the hand edit on "
            "purpose, build with `spec_build.py %s -o %s --discard-hand-edit`"
            % (out, baseline, changed, "" if changed == 1 else "s", first + 1,
               shown, spec_arg, shlex.quote(out)))


def refuse_unexpired_proposals(args, spec_text):
    """True (after writing the refusal) when this rebuild would open a round over
    a saved reply that accepted a proposal untouched (BL-840). The wrap opens the
    round from that state (a reply saved for the open round), with or without
    --new-round; the round transition is the verb's, which expires the proposals
    the reader accepted, and a round opened here would show them again, live.
    So does a `{provisional}` pick the reply withdrew (BL-822): the verb drops its
    marker, a round opened here would ship it checked again."""
    if not (wrap_report._current_round(args.out) >= 1
            and wrap_report.reply_saved(args.out)):
        return False
    import spec_verbs                       # lazy: spec_verbs imports this module
    accepted = spec_verbs.unexpired_proposals(args.spec, args.out, spec_text)
    withdrawn = spec_verbs.withdrawn_provisional(args.spec, args.out, spec_text)
    if not accepted and not withdrawn:
        return False
    cmd = [os.path.join(os.path.dirname(os.path.abspath(__file__)), "spec_verbs.py"),
           "new-round", args.spec, "--out", args.out]
    cmd += ["--lang", args.lang] if args.lang else []
    cmd += ["--discard-hand-edit"] if args.discard_hand_edit else []
    ids = lambda xs: ", ".join("#" + i for i in xs)
    why = (["accepted the proposal%s %s untouched, and show %s again as open"
            % ("" if len(accepted) == 1 else "s", ids(accepted),
               "it" if len(accepted) == 1 else "them")] if accepted else []) + \
          (["withdrew the {provisional} pick on %s, and ship it checked again"
            % ids(withdrawn)] if withdrawn else [])
    sys.stderr.write(
        "spec-build: refused: this rebuild would open round %d over the saved "
        "reply, which %s. Run `python3 %s` instead (it expires accepted proposals "
        "and withdrawn provisional picks and opens the round); nothing was written\n"
        % (wrap_report._current_round(args.out) + 1, "; and ".join(why),
           " ".join(shlex.quote(c) for c in cmd)))
    return True


# --- CLI ---------------------------------------------------------------------
def main(argv):
    p = UsageParser(
        prog="spec_build.py",
        form="spec_build.py <spec.md> [-o <out.html> [--check] [--new-round [--no-reply]] "
             "[--discard-hand-edit]] "
             "[--lang es|en] [--title <title>]",
        description="Build a page spec into artifact-kit HTML.")
    p.add_argument("spec", metavar="<spec.md>", help="the page spec")
    p.add_argument("-o", dest="out", metavar="<out.html>",
                   help="write the WRAPPED page here (wrap-report.sh supplies "
                        "the document envelope, the kit and the build stamp). "
                        "Without it the page BODY goes to stdout")
    p.add_argument("--check", action="store_true",
                   help="fail on an unclosed code fence that swallowed `:::` blocks, and "
                        "exit with the contract's status: the wrap behind -o "
                        "already runs check-artifact.sh (with --prev and "
                        "--new-round) on every build, so this does not run it "
                        "again. Needs -o: the contract cannot be checked against "
                        "a pipe (BL-126)")
    p.add_argument("--lang", default=None, choices=LANGS,
                   help="the page's language when the masthead does not "
                        "declare one with lang=\u2026 (default: the project "
                        "profile's language, else es). A "
                        "declaration wins: the language is the page's, not the "
                        "command's")
    p.add_argument("--title", default=None,
                   help="the document title. Default: the masthead's")
    p.add_argument("--new-round", action="store_true",
                   help="passed to wrap-report.sh: this build opens a new reader "
                        "round, refused unless save-reply.sh saved the reply to "
                        "the open one (BL-507). Needs -o")
    p.add_argument("--no-reply", action="store_true",
                   help="with --new-round, passed to wrap-report.sh: the session "
                        "opens the round although the reader sent no reply (BL-824)")
    p.add_argument("--discard-hand-edit", action="store_true",
                   help="rebuild over a built page that was edited by hand "
                        "(its HTML differs from the last build), discarding "
                        "the edit. Without it the build refuses. Needs -o")
    args = p.parse_args(argv)

    try:
        with open(args.spec, encoding="utf-8") as fh:
            spec_text = fh.read()
    except OSError as exc:
        usage_exit(p.form, "cannot read the spec: %s" % exc)
    except UnicodeDecodeError as exc:
        sys.stderr.write("spec-build: %s is not UTF-8 (byte 0x%02x at offset %d) "
                         "— save the spec as UTF-8\n"
                         % (args.spec, exc.object[exc.start], exc.start))
        return 2
    if args.check and not args.out:
        usage_exit(p.form, "--check needs -o <out.html>")
    if args.new_round and not args.out:
        usage_exit(p.form, "--new-round needs -o <out.html>")
    if args.no_reply and not args.new_round:
        usage_exit(p.form, "--no-reply needs --new-round")

    try:
        # A silent spec follows the profile the wrap and lang-follows-profile
        # read, looked up from where the page lands (as the wrap does).
        # Only the primary subtag, as lang-follows-profile compares it.
        lang = resolve_lang(spec_text, args.lang, args.out)
        # Before build(): a gallery copies its captures beside the page while
        # it builds, and a refusal must leave no `<name>-assets/` behind.
        refuse_missing_visual(spec_text)
        if args.out:
            defect = (None if args.discard_hand_edit
                      else hand_edit_defect(args.out, args.spec))
            if defect:
                sys.stderr.write("spec-build: %s\n" % defect)
                return 1
            if refuse_unexpired_proposals(args, spec_text):
                return 1
        warnings = []
        body = build(spec_text, lang=lang,
                     base_dir=os.path.dirname(os.path.abspath(args.spec)),
                     page=args.out, warnings=warnings)
        title = args.title or page_title(spec_text)
    except (SpecSyntaxError, SpecBuildError) as exc:
        sys.stderr.write("%s:%d: %s\n" % (args.spec, exc.line, exc.message))
        return 1
    for check, line, msg in warnings:
        sys.stderr.write("WARN [%s] %s:%d: %s\n" % (check, args.spec, line, msg))
    if args.check and any(c == "unclosed-code-fence-swallows-blocks"
                          for c, _, _ in warnings):
        # BL-848: the page would be a valid kit page, so the contract passes it;
        # only the spec knows its blocks went into a code fence (WARN above).
        # Refused BEFORE the wrap: a failing build leaves the page as it was.
        sys.stderr.write("spec-build: --check fails: an unclosed code fence "
                         "swallowed `:::` blocks (see the WARN above); the "
                         "page was not written\n")
        return 1

    if not args.out:
        sys.stdout.write(body)
        return 0
    if not title:
        sys.stderr.write("spec-build: no document title — give the masthead a "
                         "title, or pass --title\n")
        return 2

    # Through STDIN, not a temp file: `--in` would leave a path beside the page
    # for the window of the wrap, and the wrap keeps the author's source itself
    # (`<baseline>.body`). Content on stdin is page markup, which is what this is.
    # A failed FIRST build leaves no page, and the wrap keeps its attempt under
    # `.aidex-artifact-prev/` for an author with no other copy. Here the spec is the
    # source, so that folder, when THIS build created it, is only residue (BL-624).
    prev_dir = os.path.join(os.path.dirname(os.path.abspath(args.out)),
                            ".aidex-artifact-prev")
    prev_existed = os.path.isdir(prev_dir)
    rc = subprocess.run(["bash", WRAP, "--title", title, "--lang", lang,
                         "--out", args.out, "--spec",
                         os.path.relpath(os.path.abspath(args.spec),
                                         os.path.dirname(os.path.abspath(args.out)))]
                        + (["--new-round"] if args.new_round else [])
                        + (["--no-reply"] if args.no_reply else []),
                        input=body.encode("utf-8")).returncode
    if rc != 0:
        if not prev_existed and not os.path.exists(args.out):
            # The folder is shared by every page beside this one: remove only this
            # page's own names, then the folder if that left it empty.
            removed = []
            for suffix in (".failed", ".failed.body", ".failed.body.md"):
                own = os.path.join(prev_dir, os.path.basename(args.out) + suffix)
                try:
                    os.unlink(own)
                    removed.append(own)
                except OSError:
                    pass
            try:
                os.rmdir(prev_dir)
            except OSError:
                pass
            if removed:
                sys.stderr.write("spec-build: removed %s (this build's attempt; "
                                 "the paths above no longer exist). Fix %s and "
                                 "build again.\n"
                                 % (" and ".join(removed), args.spec))
        return rc
    # --check adds nothing after a wrap that returned 0: with --out the wrap returns
    # 0 only when its own run of check-artifact.sh exited 0 (a missing checker is
    # exit 3, every early refusal is non-zero), and that run is the stricter one
    # (--prev, --new-round). A second run cost 2-14 s a build under load.
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
