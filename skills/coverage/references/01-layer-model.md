# The six-layer model

## Contents

- [The six-layer model](#the-six-layer-model)
- [The layer-assignment rubric](#the-layer-assignment-rubric)
- [Which browser tests stay](#which-browser-tests-stay)
- [Vocabulary: "pyramid" versus "trophy"](#vocabulary-pyramid-versus-trophy)

What a backend + SPA frontend + browser stack admits as distinct test
layers, built from what each tool's own documentation says it is for — not from a
transcribed consultation artifact. Each layer names the tool, the primary source that
defines its scope, and the question it is suited to answer.

The tool column is illustrative — it names one example stack (Django + Vue), so the
layers are concrete. The layer definitions and the rubric below are the doctrine; what a test
at a given layer looks like in a given framework is the stack pack named by the project's
`profiles/testing.md` (`references/14-testing-profile.md`).

| # | Layer | Tool | Answers |
|---|---|---|---|
| 1 | Backend unit | `django.test.TestCase` / pytest-django | Given this model/service/manager method, is the computed result correct? |
| 2 | Backend API / contract | DRF `APIClient` / `APITestCase`, `drf-spectacular` schema | Given this HTTP request, is the response correct, and does it match the declared OpenAPI contract? |
| 3 | Frontend unit | Vitest | Given this pure function or composable, is the computed value correct? |
| 4 | Frontend component | Vitest + a Vue mounting library | Given this component's props/state, does it render the right output and emit the right events? |
| 5 | Frontend integration (mocked network) | Vitest + MSW | Given a component wired to a real API client against a mocked network layer, does the UI react correctly to a given server response, including error responses? |
| 6 | End-to-end | Playwright | Given the real browser, the real backend, and the real network, does the user-visible flow work — including anything that depends on actual rendering, layout, or navigation? |

**Sources, each with its date checked and the version it describes:**

- **Layer 1.** Django documentation, *Testing tools* — `django.test.TestCase` rolls its
  transaction back, `TransactionTestCase` truncates. The quote, URL and check date live in
  the stack pack for a Django backend, if the project has one; not duplicated here.
- **Layer 2.** Django REST Framework documentation, *Testing* and *Schemas* — DRF ships
  `APIClient`/`APITestCase` for making authenticated requests against views in tests, and
  deprecates its built-in OpenAPI schema generation in favour of `drf-spectacular`. The
  quote, URL and check date live in [02-best-practices.md](02-best-practices.md) item 5;
  not duplicated here. Version pinned by the plan that created this corpus: DRF 3.18
  (unverified against the fetched page, which does not print a version number).
- **Layers 3–4.** Vitest documentation, *Guide* — "Vitest ... is a next generation testing
  framework powered by Vite," with browser-mode component-testing support documented for
  Vue and other frameworks. Version on the fetched page: **v4.1.11**, matching the plan's
  "Vitest 4.1". `vitest.dev/guide/`, checked 2026-08-23.
- **Layer 5.** MSW (Mock Service Worker) documentation, `setupServer().listen()` —
  `onUnhandledRequest` accepts `"warn"` (default), `"bypass"` and `"error"`. The quote, URL
  and check date live in the Vue stack pack named by `profiles/testing.md` `testing_packs` (its `02-msw-traps.md`); not
  duplicated here. Version not printed on the fetched page; carried as **unverified**
  against a specific MSW release.
- **Layer 6.** Playwright documentation, *Getting started* — "Playwright Test is an
  end-to-end test framework for modern web apps... Playwright supports Chromium, WebKit and
  Firefox on Windows, Linux and macOS, locally or in CI, headless or headed." No version
  number was printed on the fetched page (a Node.js support matrix and a 2026 copyright
  notice were the only version-adjacent text); the plan's cited version, Playwright 1.62, is
  carried as **unverified** against this fetch and should be re-checked against a release
  changelog before being stated as fact elsewhere. `playwright.dev/docs/intro`, checked
  2026-08-23.

## The layer-assignment rubric

**Test the decision, not the pixels — except when the browser is what decides.**

Ask what would make the test fail if the code were wrong, and put the test at the lowest
layer that can observe that failure:

1. **Is the thing being verified a computation, a persisted value, or an authorization
   decision?** (a total, a saved row, a 403 versus a 200) — Layer 1 or 2. Nothing above
   backend adds information; it only adds cost and flake surface.
2. **Is it "does this component produce the right output/events for these props/state,"
   with no real network and no real backend?** — Layer 3 or 4.
3. **Is it "does the UI correctly react to a specific server response, including an error
   response, without needing the real backend to be reachable"?** — Layer 5. This is the
   layer for "the form shows a validation error when the API returns 400", not Layer 6.
4. **Is the correctness question only answerable by an actual browser** — real CSS layout,
   real focus order, a real router navigation, a drag interaction, something a real user's
   browser does that jsdom/happy-dom does not implement — **or does it exercise the real
   integration of frontend, backend, and database together**? — Layer 6, and only then.

**The rubric's failure mode is over-assignment to E2E**, not under-assignment: E2E is the
layer that can observe everything, which makes it tempting to default to when unsure. That
is the wrong default — it is also the slowest and flakiest layer (the per-test cost
asymmetry between layers is measured by the playbook's `m4` invocation-floor step,
`skills/audit/assets/templates/methodology/test-coverage.md.template`; this skill does
not carry those figures). Assign down, and only move a test up when a lower layer provably
cannot see the failure.

## Which browser tests stay

The rubric places one test; this rule bounds the fixed browser suite. A fixed browser
test stays, or is added, only when the three hold:

1. If it breaks, someone loses money, access or data, or a legal record is wrong.
2. The failure only shows with browser, web, server and database together.
3. No server or component test can hold it.

One flow per risk, about ten per project, under three minutes in total. Going over needs
a named risk. Both figures are a judgment, not a measurement.

| What is checked | Where it is held |
|---|---|
| Amounts, permissions, states, isolation between companies or tenants | Server test (layers 1-2) |
| Sorting, filters, columns, messages, field errors, buttons | Component test (layers 3-5) |
| A flow that meets the three conditions | Fixed browser test (layer 6) |
| Looks, and a full pass over the screens | An agent's smoke before publishing, not a fixed test |

**Moving an existing case down.** Every case that leaves names the lower test that holds
it, seen red once. That test covers every row of the case, not one example: a lower test
that exists but is weaker than the case it replaces is how the fault gets through.

**No existing test is deleted before the project's owner has seen the list.** Applying
this rule to a suite produces that list; it does not authorise the deletion.

## Vocabulary: "pyramid" versus "trophy"

Recorded as a vocabulary problem, not a debate this document resolves. Both shapes make
the same underlying claim — most tests sit below the browser layer, E2E a thin top layer
— and differ only on where the bulk sits among the non-E2E layers (pyramid: mostly unit;
trophy: mostly integration).

For this stack the six-layer model above is the operative artifact whichever term an
author reaches for: it names six layers, not a ratio, and the rubric decides layer by
test rather than by target percentage. Neither shape is cited here as settled research;
the usual Cohn/pyramid and Dodds/trophy attributions are **unverified** against a primary
source and should be treated as such if precision on authorship matters.
