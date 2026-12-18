# Your PRs: Build Plan for One Coordinated Release

This is the brief for the **coordinating agent** (Claude Code, started in the Nudge checkout). It builds every phase of
[2026-12-17_your-prs.md](2026-12-17_your-prs.md) with subagents, verifies each phase on its own, verifies the whole
together, and prepares **one** release. The spec says *what* to build; this file says *how the work is run*.

## Outcome

- One integration branch, `feat/your-prs`, holding all seven phases, each merged in as its own reviewed PR.
- One pull request `feat/your-prs` → `main`, titled `feat: track your own PRs alongside review requests`, verified
  end to end, **left open for the owner to merge**. Squash-merging it ships exactly one release (a minor bump; the
  notes come from that one PR).

## Ground rules

1. **Never push to, merge into, or rebase `main`.** `release.yml` ships a signed update to every user on each push
   to `main`. Merging the final PR is the owner's call alone.
2. Build agents write to `foobarnes/nudge`. Phase 6 tests GitHub mutations against an injected fake transport.
   A live test requires the owner to name a throwaway repository and explicitly authorize the write in chat.
   The app can write to watched repositories where the signed-in user has permission.
3. Follow `AGENTS.md`: XcodeGen, `make` targets, Conventional Commit titles, one dev instance per worktree with
   `make run LABEL="…"` in the background and `make stop` after. Never `make stop-all`, never touch `/Applications`,
   never kill a process named `Nudge`.
4. Every agent works in its **own git worktree** (Claude Code's worktree isolation, or
   `git worktree add .claude/worktrees/<name> -b <branch> feat/your-prs`). Nobody edits the owner's main checkout.
5. The design is the spec plus `docs/images/your-prs/*.jpg`. Every builder and verifier **opens the images** for
   its phase before starting. Where the images and current `main` disagree on control style or sizes, `main` wins
   (spec: "Reconciling with #43").
6. Ask the owner only at the checkpoints below; otherwise decide, note the decision in the PR, and keep going.

## Checkpoints (stop and ask the owner)

| When | What to ask |
| ---- | ----------- |
| After Wave 0 | Show the plan, branch, worktree names and any spec gaps found. Confirm the three open questions (defaults below). |
| Before any live GitHub write (Phase 6) | Name the throwaway repo and confirm. Skip live writes if not given; fakes suffice. |
| After integration verification | Share the final PR, evidence and the owner's manual checklist. Do not merge. |

**Product decisions confirmed at Wave 0:** (1) a "comments" review stops being your move
when you push or that reviewer gives a verdict; (2) Nudge reviewers re-requests review through GitHub (Phase 6);
(3) Merge uses the only enabled method, or GitHub’s choice for the signed-in viewer when multiple methods are
enabled. Confirmation names the actual method; the split menu offers other allowed methods. This supersedes
the Wave 0 repository-default wording (P6 ownership exception: the coordinator approved this spec and plan update).

## Branches and pull requests

```text
main ─────────────────────────────────────────────────────────────── (untouched until the owner merges)
  └─ feat/your-prs  (integration; draft PR into main from Wave 0, status table in its description)
       ├─ your-prs/p1-foundation   → PR into feat/your-prs
       ├─ your-prs/p2-list         → PR into feat/your-prs
       ├─ your-prs/p3-pills        → …
       ├─ your-prs/p4-notifications
       ├─ your-prs/p5-actions
       ├─ your-prs/p6-writes
       └─ your-prs/p7-filters
```

- Phase PRs target `feat/your-prs`, use the phase's Conventional Commit title, and are **squash-merged** by the
  coordinator after they pass verification. CI (`ci.yml`) runs on every PR; `release.yml` doesn't, so these merges
  never ship anything.
- After each merge, the coordinator rebases the other open phase branches onto `feat/your-prs` (or asks their
  builders to) and re-runs `make test` on the integration branch.
- The draft PR into `main` is opened in Wave 0 and stays a draft until the end. Its description carries a status
  table (phase, PR, builder, verifier verdict, merged) that the coordinator keeps current.

## Waves and dependencies

```text
Wave 0  Set-up (coordinator)
Wave 1  P1 Foundation ─────────────────────────────────────────────┐
Wave 2  P2 List          P4 Notifications          P5 Actions        │ (parallel, after P1)
Wave 3  P3 Pills/menu    P7 Filters                P6 Writes         │ (parallel, after P2; P6 also after P4)
Wave 4  Integration verification → final PR (coordinator + final verifier)
```

Run at most three builders at once. Merge within a wave one PR at a time, in the order listed.

### File ownership (to keep parallel work from colliding)

| Phase | Owns | Must not change |
| ----- | ---- | --------------- |
| P1 | `Contracts.swift` (all new settings keys, migration, `NudgeIntents` additions with no-op defaults, state fields), `AuthoredPR.swift`, `StageResolver.swift`, `GitHubClient/Models.swift`, `SyncEngine.swift`, `Tokens.swift` (all stage colours), `Samples.swift` authored samples, filter model types, settings coverage, GraphQL and dev fixtures | Views |
| P2 | `StageChip`, `StageTrack`, `ListFilterBar`, `PRRowView`, `PRHoverCard`, `DropdownView`, `RowArrangement`, `ListSettingsView`, list gallery scenes | Pill, notifications, actions files |
| P3 | `YourPill`, `PillView`, `App/PillPanel.swift`, `App/MenuBarGlyph.swift`, `App/StatusItemController.swift`, `GeneralSettingsView`, pill gallery scenes | List files (reuse `StageChip` as is) |
| P4 | `AuthoredNotificationPlanner`, `NotificationPlanner` (only to wire), `App/NotificationService.swift`, `App/NewRequestCue.swift` (sound timing), `NotificationSettingsView`, mute state and intent wiring in `NudgeController` | Pill visuals |
| P5 | `ActionTemplate`, `App/ActionRunner.swift` (Fix my PR path), `ActionsSettingsView` | Row layout (fill in the P1 intent; P2 already calls it) |
| P6 | new `GitHubWriter.swift` (mutations), confirmation sheet, the Phase 6 intents, banner Merge | Everything else, except wiring calls |
| P7 | filter rule evaluation, filter application in `NudgeController`/`RowArrangement`, the Filters card | — |

`GalleryApp.swift` and `Samples.swift` are shared: each phase appends its own block, and the coordinator resolves
conflicts there. A change outside a phase's column needs a line in its PR saying why.

## Wave 0: set-up (coordinator)

1. `git fetch`; create `feat/your-prs` from `origin/main`; commit the spec, this plan and `docs/images/your-prs/`
   as `docs: spec and build plan for your PRs`; push; open the draft PR into `main`.
2. Baseline: `make test`, and render every existing NudgeGallery scene to PNG (the `Snapshot` helper in
   `NudgeUITests`, or the gallery app). Save them under `.claude/baseline/` (untracked); Wave 4 compares against them.
3. Read the spec end to end, map it to the code, and list gaps or contradictions. **Checkpoint.**

## Phase briefs

Each builder gets: its brief below, the spec, its images, the file-ownership row, and the builder template.

### P1 Foundation · `feat: track your open PRs and their stage`
- Scope: spec "GitHub query", "Stage resolution", "Data model"; every new settings key with migration
  (`runOnStart` → `runOn`); all `NudgeIntents` additions as no-ops; stage colour tokens; authored sample PRs that
  match the images (tinyparse #512 failing, acme/api #4219 changes, #4230 ready, widgets-inc/web #941 in review,
  acme/infra #97 running, plus comments, conflict, no-reviewer, draft, blocked and merged samples); fixtures; cost logging.
  Extend `-NudgeFixture` with authored data while preserving review-only fixtures.
- `trackAuthored` defaults to **false** on the branch; Wave 4 flips it.
- Done when: `StageResolver` tests cover every stage, precedence ties, `UNKNOWN` mergeable, bots, team-only
  reviewers, the viewer's own reviews; a settings file saved by `main` decodes; an authored-query failure leaves
  review requests working; `make test` green.

### P2 List · `feat: show your PRs in the list`
- Scope: spec "Stage chip and track", "The list", "Settings › List" (minus Filters); images 01–04, 08, 10, 14.
- Done when: with Track off, the existing list scenes match the baseline pixel for pixel; All / To review / Your PRs
  behave as specified (no avatars under Your PRs); tooltips and hover card match the images; VoiceOver labels in
  words; works at 392 pt (dropdown) and 420 pt (widget).

### P3 Pills and menu bar · `feat: a pill and menu bar count for your PRs`
- Scope: spec "The pills", "Menu bar", "Settings › General"; images 05–07, 13.
- Done when: twin pills side by side and stacked, at top and bottom anchors; an emptied pill shrinks away;
  hovering your pill keeps stage counts visible without opening the list; clicking the pill or any chip, or activating
  it with VoiceOver, opens Your PRs; the timer still opens All on hover or click. Violet cue on a your-move stage
  change; the new glyph is a template image on light and dark menu bars; split count hides each half at zero.

### P4 Notifications · `feat: notifications for your PRs`
- Scope: spec "Notifications", "Settings › Notifications"; image 12, 15.
- Done when: planner unit tests cover each event × Banner / Pill only / Off, Hidden / Silent orgs, mute, working
  hours, combining, reminders; `YOUR_PR` actions route correctly; delivered banners reconcile when a PR leaves your
  move; review-request notifications unchanged (their tests untouched and green).

### P5 Actions · `feat: fix my PR actions`
- Scope: spec "Actions", "Settings › Actions"; images 10, 16.
- Done when: Fix my PR runs only matching actions and falls back to the right GitHub page; `{feedback}` and
  `{failing}` pass hostile text (quotes, `$(…)`, newlines, NUL) as literal values, with tests like the existing
  quoting tests; migration of `runOnStart` verified.

### P6 Writes · `feat: merge and nudge reviewers from Nudge`
- Scope: spec "Security Considerations", the Phase 6 actions, banner Merge.
- Done when: mutations are tested with a fake transport (success, insufficient scope, merge blocked, auto-merge
  not allowed); every write confirms first per repo and names the method; failures show the fix and never retry in a
  loop. Live check only at the checkpoint.

### P7 Filters · `feat: list filters`
- Scope: spec requirement 13, "Settings › List" Filters card; image 14.
- Done when: rules (author, label, repo glob, base branch, size, title) apply to the list, both counts and
  notifications; tests per field; an empty rule set changes nothing.

## Subagent templates

### Builder

```text
You are building Phase <N> (<title>) of the Your PRs feature for Nudge.
Read: AGENTS.md, docs/specs/2026-12-17_your-prs.md (whole), docs/specs/2026-12-17_your-prs-build-plan.md
(your phase brief and the file-ownership table), and open these images: <list>.
Work only in worktree <path> on branch your-prs/p<N>-<name>, based on feat/your-prs.
Stay inside your phase's files; if you must touch another, say why in the PR.
Write tests first where the brief lists them. Use `make test`, and `make run LABEL="your PRs p<N>"` in the
background with `make stop` after. Render the gallery scenes you add or change to PNG and compare them with the
images; note every visible difference and fix the ones that aren't deliberate.
Finish with: a PR into feat/your-prs titled "<title>", whose description has Summary, the phase's done-when list
ticked with evidence, screenshots (yours beside the design image), decisions you made, and anything left open.
Report back the PR link and a five-line summary.
```

### Verifier (fresh context, never the builder)

```text
You are verifying Phase <N> of the Your PRs feature for Nudge. You did not build it; be skeptical.
Read the spec, the build plan's Phase <N> brief, and open its images. Check out PR <link> in your own worktree.
1. Run `make test`. 2. Render the phase's gallery scenes and compare with the images and, for unchanged scenes, the
baseline in .claude/baseline/. 3. Read the diff against each done-when item, the spec's copy tables and colour
tokens, and the file-ownership rules. 4. Check accessibility labels, Reduce Motion fallbacks, and that other people's
text never reaches a shell, URL or markup unescaped. 5. With Track your PRs off, confirm nothing else changed.
Reply with PASS or FAIL, then a numbered list of findings (file:line, what's wrong, what the spec or image says).
Do not fix anything yourself.
```

### Loop

Builder → verifier. On FAIL, the coordinator sends the findings to the builder (same session if possible), then
verifies again with a **new** verifier. After three failed rounds, stop that phase and report it at the next
checkpoint. On PASS, squash-merge into `feat/your-prs`, update the status table, rebase the open branches.

## Wave 4: integration verification

Run in a fresh worktree of `feat/your-prs`, after all seven phases are merged:

1. Flip `trackAuthored` to default **true**, in its own commit (`feat: track your PRs by default`).
2. `make clean`, `make bootstrap` if needed, `make build`, `make test`: all green.
3. Render every gallery scene. Existing scenes with Track off must match the Wave 0 baseline; new scenes are compared
   with `docs/images/your-prs/` side by side in a contact sheet committed nowhere (attach to the PR). Use a fixed
   sample clock, local avatar placeholders and matching animation capture points for before/after comparisons.
4. Fixture walk-through in a dev run (`make run LABEL="your PRs RC"`, fixture mode with authored fixtures): every
   stage appears, filters switch, sections collapse, pills go twin / stacked / single / all clear, counts match.
   Hold the pointer still over your pill for several seconds: the stage counts stay put, even with one stage and no
   reviews. Click the farthest chip → Your PRs. Press Escape, leave and return → counts only. Move to the timer → All.
5. Live read-only run with the owner's `gh` login: log `rateLimit.cost` for both queries over 10 syncs and report
   points per hour against the 5,000 budget.
6. Migration: launch with a settings file saved by the current release; nothing is lost; `runOn` migrated.
7. A **final verifier** subagent (fresh) checks the whole diff against the spec's Acceptance Criteria 1–9 and Security
   Considerations, and reads every new user-facing string against the spec's copy.
8. Fix anything found through the builder → verifier loop on a `your-prs/fixes` branch.
9. Write release notes in the final PR description (what's new, how to turn it off, the first-write confirmations),
   mark the draft PR **ready for review**, and stop. **Checkpoint.**

### Owner's manual checklist (put it in the final PR)

- [ ] Real banners for a failing check, changes requested and comments on one of your PRs
- [ ] Twin pills side by side and stacked, at top and bottom of the screen
- [ ] Menu bar split count on a light and a dark menu bar
- [ ] Fix my PR runs your real action in your terminal
- [ ] Merge from a row on a throwaway PR (Phase 6), with the confirmation
- [ ] Turning Track your PRs off returns Nudge to exactly today's behaviour

## Reporting

At each checkpoint and at the end, report: the status table, open risks, decisions made on the owner's behalf, and
links. Keep it short; the PRs hold the detail.
