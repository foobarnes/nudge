# Keep routine dev runs out of notification setup

Every worktree has its own bundle ID. Requesting permission on every Debug launch asks macOS to remember each short-lived instance, even for a screenshot.

- Debug must not access `UNUserNotificationCenter` by default. Skip delegate and category registration, permission, posting, reconciliation and sound queries. Keep the app's own cues and in-memory UI working.
- For intentional real-banner QA, `make run ARGS="-NudgeNotifications YES"` opts in for that launch only. Use the existing notification path, including banner actions and stale review cleanup.
- Release always uses the real notification center. Keep bundle IDs, per-worktree settings, login items, and process handling unchanged.

This prevents new authorization requests; it does **not** remove existing entries. [UserNotifications](https://developer.apple.com/documentation/usernotifications/unusernotificationcenter) can remove the current app's pending and delivered notices, not other bundle IDs' notices or System Settings rows. Launch Services may still list dev apps. Don't modify system databases, preferences or other worktrees.

Verify with a fake notification center: ordinary Debug never acquires it (including a fixture launch), explicit Debug opts in, and Release ignores the switch. Build both configurations without launching the app.
