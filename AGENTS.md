# AGENTS.md

Nudge is a macOS menu bar app (AppKit shell, SwiftUI views) for pull requests waiting on your review. The Xcode
project is generated from `project.yml` by XcodeGen; logic lives in the `Packages/NudgeKit` Swift package.

## Commands

```sh
make bootstrap   # once: Brewfile tools + generate Nudge.xcodeproj
make build       # build the dev app (Debug)
make run         # build and run this worktree's dev app in the foreground; Ctrl-C quits. LABEL="...", ARGS="..."
make stop        # quit this worktree's dev build; never other worktrees' or the installed release
make stop-all    # quit every running dev build, from any worktree
make test        # package tests (swift test in Packages/NudgeKit)
make dmg         # Release build packaged into an unsigned build/Nudge.dmg; installs nothing
make clean       # make stop, then remove DerivedData, the generated project, and .build
```

`make run` blocks until the app quits. From an agent, run it in the background and finish with `make stop`.

## Parallel dev builds

Each worktree's dev build is its own instance, named after the worktree folder (`INSTANCE`, e.g. `toadfish`): its own
bundle ID `io.github.foobarnes.nudge.dev.<instance>`, so its own settings, and its own tag in the menu bar. Agents in
different worktrees can run and test at the same time without quitting or reconfiguring each other's app.

- Name your run so the user can tell it apart: `make run LABEL="pill snap fix"`. The label replaces the instance in
  the menu bar (long ones truncate there; the right-click menu shows it whole) and in the item's accessibility label.
  Without `LABEL`, `make run` asks for one only when stdin is a terminal, so a background run never waits on it.
- Only use `make stop-all` when the user asks; it quits other agents' runs too.
- Debug builds skip macOS notifications by default. For real banner QA, pass `ARGS="-NudgeNotifications YES"`
  to `make run`; macOS may ask for permission once per instance.

## Dev build vs. installed release

These are two separate apps. Keep them apart:

| | Dev (Debug) | Release |
| --- | --- | --- |
| Bundle | `Nudge Dev.app` | `Nudge.app` |
| Process (executable) | `Nudge PRs Dev` | `Nudge PRs` |
| Bundle ID | `io.github.foobarnes.nudge.dev.<instance>` | `io.github.foobarnes.nudge` |
| Shown as | "Nudge Dev (<instance>)", the label or instance in the menu bar | "Nudge" |
| Comes from | `make run` / `make build` | GitHub Releases only (auto-updates through Sparkle) |

- Never copy a local build into `/Applications`. Local builds are ad-hoc signed and have no Sparkle key, so one
  would replace the user's release and turn off its updates.
- Never quit apps by the bare name `Nudge` (`killall Nudge`, `pkill -x Nudge`). macadmins Nudge, an MDM OS-update
  tool, runs as `Nudge`, which is why this app's executable (`EXECUTABLE_NAME`) is `Nudge PRs`. Use `make stop`
  for dev builds.

## Shipping

- PR titles must be Conventional Commits (`feat:`, `fix:`, `chore:`, …), checked by `pr-title.yml`.
- Every merge to `main` releases: the version comes from those titles, and the build is signed, notarized, and
  published with a Sparkle appcast. See [docs/releasing.md](docs/releasing.md).
- The design spec lives in [docs/specs/](docs/specs/).
