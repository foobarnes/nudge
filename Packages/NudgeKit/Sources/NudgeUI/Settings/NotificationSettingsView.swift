import NudgeCore
import SwiftUI

struct NotificationSettingsView: View {
    let state: NudgeState
    let intents: NudgeIntents
    @Environment(\.authoredNotificationsPreview) private var preview
    @State var showAuthored = false
    @State private var newRepo = ""
    @State private var addProblem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    SettingsHeader(title: "Notifications", subtitle: isAuthored
                                   ? "What reaches you about your own PRs. Orgs and repos can override."
                                   : "Pick how each organization reaches you. A repo can override its org.")
                    if state.settings.trackAuthored {
                        Spacer(minLength: 0)
                        Picker("Notification settings page", selection: $showAuthored) {
                            Text("Review requests").tag(false)
                            Text("Your PRs").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                if isAuthored { AuthoredAlertSettings(state: state, intents: intents) }
                legend
                ForEach(orgs) { org in
                    SettingsCard(padding: 6) {
                        OrgRulesCard(org: org, overrides: overrides(for: org.login), state: state, intents: intents,
                                     authored: isAuthored)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        TextField("owner/repo", text: $newRepo)
                            .textFieldStyle(SettingsFieldStyle())
                            .frame(maxWidth: 260)
                            .onSubmit(addOverride)
                            .accessibilityLabel("Add repo override")
                        Button("Add repo override", action: addOverride).buttonStyle(SettingsButtonStyle())
                            .fixedSize()
                    }
                    if isAuthored {
                        Text("Overrides here apply to your PRs only; review requests keep their own.")
                            .font(Tokens.Typo.rowSubtitle).foregroundStyle(Tokens.Palette.settingsSecondary)
                    }
                    ValidationNote(text: addProblem)
                }
            }
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(preview == .rules ? .bottom : .top)
        .onAppear { if preview != nil { showAuthored = true } }
        .onChange(of: showAuthored) { newRepo = ""; addProblem = nil }
    }

    private var isAuthored: Bool { state.settings.trackAuthored && showAuthored }
    private var repoRules: [String: NotifyLevel] { isAuthored ? state.settings.authoredRepoRules : state.settings.repoRules }

    private var orgs: [OrgSummary] {
        var all = isAuthored ? state.authoredOrgs : state.knownOrgs
        var seen = Set(all.map(\.login))
        let extraOrgs = isAuthored ? Array(state.settings.authoredOrgRules.keys) : []
        for repo in Array(repoRules.keys) + extraOrgs {
            let owner = String(repo.split(separator: "/").first ?? "")
            if !owner.isEmpty, seen.insert(owner).inserted {
                all.append(OrgSummary(login: owner, isViewer: owner == state.viewerLogin, waitingCount: 0))
            }
        }
        return all.sorted { ($0.isViewer ? 1 : 0, $0.login) < ($1.isViewer ? 1 : 0, $1.login) }
    }

    private func overrides(for org: String) -> [String] {
        repoRules.keys.filter { $0.hasPrefix(org + "/") }.sorted()
    }

    private var legend: some View {
        SettingsCard(padding: 0) {
            HStack(spacing: 18) {
                legendItem(isAuthored ? "Notify: events as set above" : "Notify: banner and timer") { Circle().fill(Tokens.Palette.accent) }
                legendItem(isAuthored ? "Silent: list and pill only" : "Silent: timer only") { Circle().fill(.white.opacity(0.5)) }
                legendItem(isAuthored ? "Hidden: not tracked" : "Hidden: ignored") { Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1) }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
    }

    private func legendItem<Swatch: View>(_ text: String, @ViewBuilder swatch: () -> Swatch) -> some View {
        HStack(spacing: 7) {
            swatch().frame(width: 8, height: 8)
            Text(text).font(Tokens.Typo.rowSubtitle).foregroundStyle(Color(hex: 0xD6D6DB))
        }
    }

    private func addOverride() {
        let repo = newRepo.trimmingCharacters(in: .whitespaces).lowercased()
        guard let problem = Self.validate(repo) else {
            addOverride(repo: repo)
            newRepo = ""
            addProblem = nil
            return
        }
        addProblem = problem
    }

    func addOverride(repo: String) {
        // Resolve the target before updateSettings takes exclusive access to state.settings.
        let authored = isAuthored
        intents.updateSettings {
            if authored { $0.authoredRepoRules[repo] = .silent }
            else { $0.repoRules[repo] = .silent }
        }
    }

    static func validate(_ repo: String) -> String? {
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return "Use the form owner/repo." }
        let owner = parts[0], name = parts[1]
        let ownerOK = !owner.isEmpty && owner.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        let nameOK = !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }
        return ownerOK && nameOK ? nil : "Owner and repo may use letters, numbers, - _ and . only."
    }
}

private struct OrgRulesCard: View {
    let org: OrgSummary
    let overrides: [String]
    let state: NudgeState
    let intents: NudgeIntents
    let authored: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Avatar(login: org.login)
                VStack(alignment: .leading, spacing: 1) {
                    Text(org.login).font(Tokens.Typo.settingsBody.weight(.bold))
                    Text(subtitle).font(Tokens.Typo.rowSubtitle).foregroundStyle(Tokens.Palette.settingsSecondary)
                }
                Spacer()
                NotifyLevelPicker(subject: org.login, level: orgLevel)
                // Reserve the repo rows' remove-button slot so every picker in the card shares one right edge.
                Color.clear.frame(width: Self.removeWidth, height: 1)
            }
            .padding(10)
            if !overrides.isEmpty {
                VStack(spacing: 0) {
                    ForEach(overrides, id: \.self) { repo in
                        HStack(spacing: 12) {
                            Image(systemName: "doc").font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Tokens.Palette.settingsSecondary)
                            Text(repo).font(Tokens.Typo.settingsBody.weight(.semibold))
                            Spacer()
                            if authored {
                                SelectionPicker(title: "Notifications for \(repo)", selection: authoredRepoLevel(repo),
                                                options: [(.notify, "Notify"), (.silent, "Silent"), (.hidden, "Hidden"),
                                                          (nil, "Same as \(org.login)")])
                            } else {
                                NotifyLevelPicker(subject: repo, level: repoLevel(repo))
                            }
                            Button { removeOverride(repo) } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Tokens.Palette.settingsSecondary)
                                    .frame(width: Self.removeWidth, height: 20)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove override for \(repo)")
                        }
                        .padding(.vertical, 8).padding(.horizontal, 10)
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.14)).frame(width: 1.5) }
                .padding(.leading, 31)
            }
        }
    }

    private static let removeWidth: CGFloat = 20

    private var subtitle: String {
        if org.isViewer { return "Your personal repos" }
        if authored { return "\(org.waitingCount) of your PRs open" }
        return org.waitingCount == 1 ? "1 waiting" : "\(org.waitingCount) waiting"
    }

    private var orgLevel: Binding<NotifyLevel> {
        Binding(get: { (authored ? state.settings.authoredOrgRules : state.settings.orgRules)[org.login] ?? .notify },
                set: { level in
                    intents.updateSettings {
                        if authored { $0.authoredOrgRules[org.login] = level }
                        else { $0.orgRules[org.login] = level }
                    }
                })
    }

    private func removeOverride(_ repo: String) {
        if authored { authoredRepoLevel(repo).wrappedValue = nil }
        else { intents.updateSettings { $0.repoRules[repo] = nil } }
    }

    private func authoredRepoLevel(_ repo: String) -> Binding<NotifyLevel?> {
        Binding(get: { state.settings.authoredRepoRules[repo] },
                set: { level in intents.updateSettings { $0.authoredRepoRules[repo] = level } })
    }

    private func repoLevel(_ repo: String) -> Binding<NotifyLevel> {
        Binding(get: { state.settings.repoRules[repo] ?? .notify },
                set: { level in intents.updateSettings { $0.repoRules[repo] = level } })
    }
}

private struct NotifyLevelPicker: View {
    let subject: String
    @Binding var level: NotifyLevel

    var body: some View {
        SelectionPicker(title: "Notifications for \(subject)", selection: $level,
                        options: [(.notify, "Notify"), (.silent, "Silent"), (.hidden, "Hidden")])
    }
}


private struct AuthoredAlertSettings: View {
    let state: NudgeState
    let intents: NudgeIntents

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                events.frame(idealWidth: 360)
                behavior.frame(width: 288)
            }
            VStack(spacing: 16) { events; behavior }
        }
    }

    private var events: some View {
        SettingsCard {
            SettingsLabel("Events").padding(.bottom, 4)
            ForEach(AuthoredEvent.allCases, id: \.self) { event in
                if event != .checksFailed { Divider() }
                eventRow(event).padding(.vertical, 7)
            }
        }
    }

    private func eventRow(_ event: AuthoredEvent) -> some View {
        let copy = event.copy
        let tone = Tokens.StageColor.tone(copy.stage)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Chip(symbol: copy.symbol, text: copy.chip, fill: Tokens.StageColor.fill(tone),
                         color: Tokens.StageColor.text(tone))
                        .accessibilityHidden(true)
                    Text(copy.title).font(Tokens.Typo.settingsBody.weight(.semibold))
                }
                note(copy.note)
            }
            Spacer(minLength: 0)
            SelectionPicker(title: copy.title, selection: Binding(
                get: { state.settings.authoredAlerts[event] ?? event.defaultAlert },
                set: { level in intents.updateSettings { $0.authoredAlerts[event] = level } }),
                options: [(.banner, "Banner"), (.pill, "Pill only"), (.off, "Off")])
        }
    }

    private var behavior: some View {
        VStack(spacing: 16) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    SettingsLabel("Behavior")
                    behaviorRow("One sync’s updates", note: "“3 of your PRs need you”, or one banner per PR.") {
                        SelectionPicker(title: "One sync’s updates", selection: intents.setting(\.combineAuthoredUpdates, from: state),
                                        options: [(true, "One banner"), (false, "One per PR")])
                    }
                    Divider()
                    behaviorRow("Remind me", note: "While it’s still your move. Uses working hours from General.") {
                        SelectionPicker(title: "Remind me", selection: intents.setting(\.authoredReminder, from: state),
                                        options: [(0, "Off")] + [1, 4, 8, 16].map { (Double($0) * 3600, "After \($0)h of work") })
                    }
                    Divider()
                    behaviorRow("Merge from banners", note: "On adds Merge to Ready banners. Each banner shows the merge method it uses.") {
                        SelectionPicker(title: "Merge from banners", selection: intents.setting(\.allowMergeFromBanners, from: state),
                                        options: [(false, "Off"), (true, "On")])
                    }
                }
            }
            SettingsCard {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsLabel("What each choice does")
                    note("Banner: a banner and sound, and your pill’s violet cue.")
                    note("Pill only: your pill’s violet cue. No banner, no sound.")
                    note("Off: the row updates quietly.")
                }
            }
        }
    }

    private func behaviorRow<Control: View>(_ title: String, note text: String,
                                           @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: title, control: control)
            note(text).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 6)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Tokens.Typo.rowSubtitle).foregroundStyle(Tokens.Palette.settingsSecondary)
    }
}

private extension AuthoredEvent {
    var copy: (stage: Stage, symbol: String, chip: String, title: String, note: String) {
        switch self {
        case .checksFailed: (.failing, "xmark.circle.fill", "Failing", "Checks failed", "After your latest push. Names the failing checks.")
        case .changesRequested: (.changes, "plusminus.circle.fill", "Changes", "Changes requested", "A review that blocks merging. Quotes its first line.")
        case .comments: (.comments, "text.bubble.fill", "Comments", "Review comments", "A review that comments without approving or blocking.")
        case .conflict: (.conflict, "exclamationmark.triangle.fill", "Conflict", "Merge conflict", "When the base branch moves under you.")
        case .ready: (.ready, "checkmark.circle.fill", "Ready", "Ready to merge", "Approved, checks passed, no conflicts.")
        case .noReviewer: (.noReviewer, "plus.circle.fill", "No reviewer", "Nobody asked yet", "An hour after you open a PR with no reviewer.")
        case .approvalProgress: (.partial, "circle.lefthalf.filled", "1 of 2", "Approvals", "One approval of several; nothing to do yet.")
        case .merged: (.merged, "arrow.triangle.merge", "Merged", "Merged", "By you or anyone else. The row leaves after 5 seconds.")
        }
    }
}

enum AuthoredNotificationsPreview { case events, rules }

extension EnvironmentValues {
    @Entry var authoredNotificationsPreview: AuthoredNotificationsPreview? = nil
}
