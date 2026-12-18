import Foundation
import Observation

// Shared contract between NudgeCore (logic), NudgeUI (views), and the App shell (AppKit).
// Change a type here only with a matching update to every consumer.

// MARK: - Domain

public enum RequestTarget: Hashable, Codable, Sendable {
    case direct
    case team(org: String, slug: String)

    public var isTeam: Bool { if case .team = self { true } else { false } }
    public var label: String {
        switch self {
        case .direct: "you"
        case let .team(org, slug): "\(org)/\(slug)"
        }
    }
}

public enum Tier: Int, Comparable, Codable, Sendable {
    case fresh, amber, red
    public static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
}

public enum NotifyLevel: String, Codable, CaseIterable, Sendable { case notify, silent, hidden }

public enum DisplayMode: String, Codable, CaseIterable, Sendable { case menuBarOnly, widgetAlways, auto }

/// How the glanceable durations (the collapsed widget timer, a row's work time) read: "2h 48m" or "2h".
/// Hover cards, popovers, and the live clocks stay exact either way.
public enum DurationStyle: String, Codable, CaseIterable, Sendable { case exact, rounded }

public enum TerminalApp: String, Codable, CaseIterable, Sendable {
    case ghostty, cmux, orca, iterm, warp, wezterm, kitty, alacritty, terminal

    public var title: String {
        switch self {
        case .ghostty: "Ghostty"
        case .cmux: "cmux"
        case .orca: "Orca"
        case .iterm: "iTerm2"
        case .warp: "Warp"
        case .wezterm: "WezTerm"
        case .kitty: "kitty"
        case .alacritty: "Alacritty"
        case .terminal: "Terminal"
        }
    }

    public var bundleID: String {
        switch self {
        case .ghostty: "com.mitchellh.ghostty"
        case .cmux: "com.cmuxterm.app"
        case .orca: "com.stablyai.orca"
        case .iterm: "com.googlecode.iterm2"
        case .warp: "dev.warp.Warp-Stable"
        case .wezterm: "com.github.wez.wezterm"
        case .kitty: "net.kovidgoyal.kitty"
        case .alacritty: "org.alacritty"
        case .terminal: "com.apple.Terminal"
        }
    }
}

/// A request that is currently waiting on the viewer, as resolved from GitHub.
public struct WaitingPR: Identifiable, Hashable, Sendable {
    public var id: String { requestKey }
    public let prID: String
    public let repo: String          // "acme/api"
    public let number: Int
    public let title: String
    public let url: URL
    public let author: String
    public let headRef: String
    public let baseRef: String?
    public let labels: [String]
    public let via: RequestTarget
    public let otherTeams: [RequestTarget]
    public let requestedBy: String?
    public let requestKey: String
    public let requestedAt: Date?
    public let waitingSince: Date?
    /// nil when GitHub didn't report it (fixtures, older responses).
    public let diff: DiffStat?

    public init(prID: String, repo: String, number: Int, title: String, url: URL, author: String, headRef: String,
                via: RequestTarget, otherTeams: [RequestTarget] = [], requestedBy: String?, requestKey: String,
                requestedAt: Date?, waitingSince: Date?, diff: DiffStat? = nil,
                baseRef: String? = nil, labels: [String] = []) {
        self.prID = prID; self.repo = repo; self.number = number; self.title = title; self.url = url
        self.author = author; self.headRef = headRef; self.via = via; self.otherTeams = otherTeams
        self.requestedBy = requestedBy; self.requestKey = requestKey; self.requestedAt = requestedAt
        self.waitingSince = waitingSince; self.diff = diff; self.baseRef = baseRef; self.labels = labels
    }

    public var owner: String { String(repo.split(separator: "/").first ?? "") }
    public var name: String { String(repo.split(separator: "/").last ?? "") }
}

/// Lines and files a pull request changes.
public struct DiffStat: Hashable, Sendable {
    public let additions: Int
    public let deletions: Int
    public let files: Int
    public init(additions: Int, deletions: Int, files: Int) {
        self.additions = additions; self.deletions = deletions; self.files = files
    }

    public var lines: Int { additions + deletions }
}

public struct SyncSnapshot: Sendable {
    public let prs: [WaitingPR]
    /// Authored results before applying list or notification settings. May contain cached rows after a failure.
    public let authored: [AuthoredPR]
    public let reviewsAreComplete: Bool
    public let authoredIsComplete: Bool
    /// IDs returned by a successful capped search, before retaining any merged rows from the cache.
    let authoredCappedIDs: Set<String>?
    let authoredFetchedAt: Date
    /// Known matches can be reconciled even when the review search is incomplete.
    public let filteredReviewURLs: Set<URL>
    public var isComplete: Bool { reviewsAreComplete && authoredIsComplete }
    public let fetchedAt: Date

    public init(prs: [WaitingPR], isComplete: Bool, fetchedAt: Date, authored: [AuthoredPR] = [],
                authoredIsComplete: Bool = true, filteredReviewURLs: Set<URL> = []) {
        self.init(prs: prs, isComplete: isComplete, fetchedAt: fetchedAt, authored: authored,
                  authoredIsComplete: authoredIsComplete, authoredCappedIDs: nil, authoredFetchedAt: fetchedAt,
                  filteredReviewURLs: filteredReviewURLs)
    }

    init(prs: [WaitingPR], isComplete: Bool, fetchedAt: Date, authored: [AuthoredPR], authoredIsComplete: Bool,
         authoredCappedIDs: Set<String>?, authoredFetchedAt: Date, filteredReviewURLs: Set<URL> = []) {
        self.prs = prs
        self.authored = authored
        self.reviewsAreComplete = isComplete
        self.authoredIsComplete = authoredIsComplete
        self.authoredCappedIDs = authoredCappedIDs
        self.authoredFetchedAt = authoredFetchedAt
        self.filteredReviewURLs = filteredReviewURLs
        self.fetchedAt = fetchedAt
    }
}

// MARK: - Settings

public struct WorkHoursConfig: Codable, Hashable, Sendable {
    /// Calendar weekday numbers (1 = Sunday … 7 = Saturday).
    public var weekdays: Set<Int>
    public var startMinute: Int      // minutes after midnight, e.g. 9*60
    public var endMinute: Int        // must be > startMinute
    public init(weekdays: Set<Int> = [2, 3, 4, 5, 6], startMinute: Int = 9 * 60, endMinute: Int = 18 * 60) {
        self.weekdays = weekdays; self.startMinute = startMinute; self.endMinute = endMinute
    }
}

public struct TierThresholds: Codable, Hashable, Sendable {
    public var amberWorkHours: Double
    public var redWorkHours: Double
    public init(amberWorkHours: Double = 4, redWorkHours: Double = 8) {
        self.amberWorkHours = amberWorkHours; self.redWorkHours = redWorkHours
    }
}

public enum SnoozeOption: Hashable, Codable, Sendable {
    case minutes(Int)
    case untilTomorrow        // next calendar day at work start
    case untilNextWorkDay     // next working day at work start
    case until(Date)          // from the Custom field
}

public struct ReviewAction: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case terminal, background, openURL }
    public enum Trigger: String, Codable, CaseIterable, Sendable { case startReview, fixMyPR }
    public enum FixStage: String, Codable, CaseIterable, Sendable { case changes, failing, comments, conflict }

    public static let defaultFixWhen: Set<FixStage> = [.changes, .failing, .comments]

    public var id: UUID
    public var name: String
    public var symbol: String
    public var kind: Kind
    public var template: String
    public var repeatCount: Int
    public var runOn: Set<Trigger>
    public var fixWhen: Set<FixStage>
    /// The list checkbox controls batch participation, not the action's configured trigger or menu availability.
    public var runsAutomatically = true {
        didSet { startsReviewWhilePaused = false }
    }

    /// The review-only Settings checkbox can enable Start without resuming a paused Fix batch.
    private var startsReviewWhilePaused = false

    public var runOnStart: Bool {
        get { runOn.contains(.startReview) && (runsAutomatically || startsReviewWhilePaused) }
        set {
            startsReviewWhilePaused = newValue && !runsAutomatically
            if newValue { runOn.insert(.startReview) }
            else { runOn.remove(.startReview) }
        }
    }

    public init(id: UUID = UUID(), name: String, symbol: String, kind: Kind, template: String,
                repeatCount: Int = 1, runOnStart: Bool = false) {
        self.init(id: id, name: name, symbol: symbol, kind: kind, template: template,
                  repeatCount: repeatCount, runOn: runOnStart ? [.startReview] : [])
    }

    public init(id: UUID = UUID(), name: String, symbol: String, kind: Kind, template: String,
                repeatCount: Int = 1, runOn: Set<Trigger>, fixWhen: Set<FixStage> = ReviewAction.defaultFixWhen) {
        self.id = id; self.name = name; self.symbol = symbol; self.kind = kind; self.template = template
        self.repeatCount = repeatCount; self.runOn = runOn; self.fixWhen = fixWhen
    }

    private enum LegacyKey: String, CodingKey { case runOnStart }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        symbol = try c.decode(String.self, forKey: .symbol)
        kind = try c.decode(Kind.self, forKey: .kind)
        template = try c.decode(String.self, forKey: .template)
        repeatCount = try c.decodeIfPresent(Int.self, forKey: .repeatCount) ?? 1
        runsAutomatically = try c.decodeIfPresent(Bool.self, forKey: .runsAutomatically) ?? true
        startsReviewWhilePaused = try c.decodeIfPresent(Bool.self, forKey: .startsReviewWhilePaused) ?? false
        if let triggers = try c.decodeIfPresent([String].self, forKey: .runOn) {
            runOn = Set(triggers.compactMap(Trigger.init(rawValue:)))
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKey.self)
            runOn = try legacy.decodeIfPresent(Bool.self, forKey: .runOnStart) == true ? [.startReview] : []
        }
        fixWhen = try c.decodeIfPresent([String].self, forKey: .fixWhen)
            .map { Set($0.compactMap(FixStage.init(rawValue:))) } ?? Self.defaultFixWhen
    }

    public static let viewDiff = ReviewAction(name: "View diff", symbol: "plus.forwardslash.minus", kind: .terminal,
                                              template: "gh pr diff {number} --repo {repo}")
}

public enum ListFilterMode: String, Codable, CaseIterable, Sendable { case all, review, mine }
public enum ListOpensOn: String, Codable, CaseIterable, Sendable { case all, review, mine, lastUsed }
public enum AuthoredPlacement: String, Codable, CaseIterable, Sendable { case mixed, after, before }
public enum AuthoredDetail: String, Codable, CaseIterable, Sendable { case checksAndAge, age, checks, off }
public enum PillLayout: String, Codable, CaseIterable, Sendable { case sideBySide, stacked }
public enum MenuBarCount: String, Codable, CaseIterable, Sendable { case split, total, reviewsOnly }
public enum AlertLevel: String, Codable, CaseIterable, Sendable { case banner, pill, off }

public enum AuthoredEvent: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
    case checksFailed, changesRequested, comments, conflict, ready, noReviewer, approvalProgress, merged

    public var defaultAlert: AlertLevel {
        switch self {
        case .checksFailed, .changesRequested, .comments, .conflict, .ready: .banner
        case .noReviewer, .merged: .pill
        case .approvalProgress: .off
        }
    }
}

public struct ListFilter: Codable, Hashable, Identifiable, Sendable {
    public enum Lane: String, Codable, CaseIterable, Sendable { case review, authored, both }
    public enum Field: String, Codable, CaseIterable, Sendable { case author, label, repo, baseBranch, size, title }

    public var id: UUID
    public var lane: Lane
    public var field: Field
    public var value: String

    public init(id: UUID = UUID(), lane: Lane, field: Field, value: String) {
        self.id = id; self.lane = lane; self.field = field; self.value = value
    }
}

public struct NudgeSettings: Codable, Hashable, Sendable {
    public var displayMode: DisplayMode = .auto
    public var launchAtLogin = false
    /// Off keeps Nudge out of the Dock and the menu bar even while Settings is open.
    public var showInDock = true
    /// The pill wiggles when a request arrives and again while it goes unopened (a glow under Reduce Motion).
    public var jiggleOnNewRequests = true
    /// A soft sound on arrival (unless the banner already plays one) and with each reminder.
    public var soundOnNewRequests = true
    public var workHours = WorkHoursConfig()
    public var thresholds = TierThresholds()
    public var terminalApp: TerminalApp = .ghostty
    public var defaultSnooze: SnoozeOption = .minutes(60)
    public var lastCustomSnoozeText: String?
    public var orgRules: [String: NotifyLevel] = [:]
    public var repoRules: [String: NotifyLevel] = [:]
    public var actions: [ReviewAction] = [.viewDiff]
    public var allowedURLSchemes: [String] = []
    public var sortBy: RowSort = .longestWaiting
    public var groupBy: RowGrouping = .none
    /// Row details beyond title, repo, `+added −removed`, and the timers. Off by default to keep rows quiet; the
    /// hover card always shows the number and file count.
    public var showPRNumber = false
    public var showFileCount = false
    public var showDiffBar = false
    /// `9h 12m work` at the end of the second line. The timer's popover breaks the time down either way.
    public var showWorkTime = true
    /// Faint amber or red fill behind urgent rows. Off by default: the timer color already carries the tier.
    public var tintUrgentRows = false
    public var durationStyle: DurationStyle = .exact
    public var trackAuthored = false
    public var listOpensOn: ListOpensOn = .all
    public var placeAuthored: AuthoredPlacement = .mixed
    public var showWaitingOnOthers = true
    public var includeDrafts = false
    public var authoredDetail: AuthoredDetail = .checksAndAge
    public var filters: [ListFilter] = []
    public var pillLayout: PillLayout = .sideBySide
    public var menuBarCount: MenuBarCount = .split
    public var authoredAlerts = Dictionary(uniqueKeysWithValues: AuthoredEvent.allCases.map { ($0, $0.defaultAlert) })
    public var combineAuthoredUpdates = true
    /// Working seconds between reminders. Zero disables authored reminders.
    public var authoredReminder: TimeInterval = 8 * 3600
    public var allowMergeFromBanners = false
    public var authoredOrgRules: [String: NotifyLevel] = [:]
    public var authoredRepoRules: [String: NotifyLevel] = [:]
    public init() {}

    /// Missing keys take their defaults, so settings saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NudgeSettings()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try c.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        func choice<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        displayMode = choice(.displayMode, d.displayMode)
        launchAtLogin = try value(.launchAtLogin, d.launchAtLogin)
        showInDock = try value(.showInDock, d.showInDock)
        jiggleOnNewRequests = try value(.jiggleOnNewRequests, d.jiggleOnNewRequests)
        soundOnNewRequests = try value(.soundOnNewRequests, d.soundOnNewRequests)
        workHours = try value(.workHours, d.workHours)
        thresholds = try value(.thresholds, d.thresholds)
        terminalApp = choice(.terminalApp, d.terminalApp)
        defaultSnooze = choice(.defaultSnooze, d.defaultSnooze)
        lastCustomSnoozeText = try c.decodeIfPresent(String.self, forKey: .lastCustomSnoozeText)
        orgRules = try value(.orgRules, d.orgRules)
        repoRules = try value(.repoRules, d.repoRules)
        actions = try value(.actions, d.actions)
        allowedURLSchemes = try value(.allowedURLSchemes, d.allowedURLSchemes)
        // A choice this build doesn't know (saved by a newer one) falls back instead of failing the whole load.
        sortBy = choice(.sortBy, d.sortBy)
        groupBy = choice(.groupBy, d.groupBy)
        showPRNumber = try value(.showPRNumber, d.showPRNumber)
        showFileCount = try value(.showFileCount, d.showFileCount)
        showDiffBar = try value(.showDiffBar, d.showDiffBar)
        showWorkTime = try value(.showWorkTime, d.showWorkTime)
        tintUrgentRows = try value(.tintUrgentRows, d.tintUrgentRows)
        durationStyle = choice(.durationStyle, d.durationStyle)
        trackAuthored = try value(.trackAuthored, d.trackAuthored)
        listOpensOn = choice(.listOpensOn, d.listOpensOn)
        placeAuthored = choice(.placeAuthored, d.placeAuthored)
        showWaitingOnOthers = try value(.showWaitingOnOthers, d.showWaitingOnOthers)
        includeDrafts = try value(.includeDrafts, d.includeDrafts)
        authoredDetail = choice(.authoredDetail, d.authoredDetail)
        filters = try value(.filters, [SavedFilter]()).compactMap(\.value)
        pillLayout = choice(.pillLayout, d.pillLayout)
        menuBarCount = choice(.menuBarCount, d.menuBarCount)
        for (event, level) in try value(.authoredAlerts, [String: String]()) {
            if let event = AuthoredEvent(rawValue: event), let level = AlertLevel(rawValue: level) {
                authoredAlerts[event] = level
            }
        }
        combineAuthoredUpdates = try value(.combineAuthoredUpdates, d.combineAuthoredUpdates)
        authoredReminder = try value(.authoredReminder, d.authoredReminder)
        allowMergeFromBanners = try value(.allowMergeFromBanners, d.allowMergeFromBanners)
        authoredOrgRules = try value(.authoredOrgRules, [String: String]()).compactMapValues(NotifyLevel.init(rawValue:))
        authoredRepoRules = try value(.authoredRepoRules, [String: String]()).compactMapValues(NotifyLevel.init(rawValue:))
    }
}

/// Ignore a rule with an unknown lane or field without changing the meaning of the user's other rules.
private struct SavedFilter: Decodable {
    let value: ListFilter?
    init(from decoder: Decoder) throws { value = try? ListFilter(from: decoder) }
}

// MARK: - View-facing state

public struct AuthoredRow: Identifiable, Hashable, Sendable {
    public var id: String { pr.id }
    public let pr: AuthoredPR
    public let level: NotifyLevel

    public let isMuted: Bool
    public let snoozedUntil: Date?
    public var isSuppressed: Bool { isMuted || snoozedUntil != nil }
    public var needsYou: Bool { pr.stage.isYourMove && !isSuppressed }

    public init(pr: AuthoredPR, level: NotifyLevel = .notify, isMuted: Bool = false, snoozedUntil: Date? = nil) {
        self.pr = pr
        self.level = level
        self.isMuted = isMuted
        self.snoozedUntil = snoozedUntil
    }
}

/// One row as the UI shows it. Built by NudgeCore from a WaitingPR plus settings and the current time.
public struct PRRow: Identifiable, Hashable, Sendable {
    public var id: String { pr.requestKey }
    public let pr: WaitingPR
    public let level: NotifyLevel
    public let tier: Tier
    /// Work seconds elapsed since `pr.waitingSince` at `computedAt`; nil when the start time is unknown.
    public let workSeconds: TimeInterval?
    /// Work seconds left until the next tier; nil at Red or when unknown.
    public let workSecondsToNextTier: TimeInterval?
    public let snoozedUntil: Date?
    public let computedAt: Date

    public init(pr: WaitingPR, level: NotifyLevel, tier: Tier, workSeconds: TimeInterval?,
                workSecondsToNextTier: TimeInterval?, snoozedUntil: Date?, computedAt: Date) {
        self.pr = pr; self.level = level; self.tier = tier; self.workSeconds = workSeconds
        self.workSecondsToNextTier = workSecondsToNextTier; self.snoozedUntil = snoozedUntil
        self.computedAt = computedAt
    }
}

public struct SyncProblem: Hashable, Sendable {
    public let message: String   // "Your gh login expired."
    public let fix: String?      // "Run gh auth login"
    public init(message: String, fix: String?) { self.message = message; self.fix = fix }
}

public enum SyncStatus: Hashable, Sendable {
    case starting
    case ok(lastSync: Date)
    case stale(lastSync: Date?, problem: SyncProblem)
}

public struct OrgSummary: Hashable, Identifiable, Sendable {
    public var id: String { login }
    public let login: String
    public let isViewer: Bool
    public let waitingCount: Int
    public init(login: String, isViewer: Bool, waitingCount: Int) {
        self.login = login; self.isViewer = isViewer; self.waitingCount = waitingCount
    }
}

/// What the in-app updater last reported, for Settings and the update banner. The shell's Sparkle updater writes it.
public struct UpdateStatus: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        case idle, checking, upToDate
        case available(version: String)
        /// The user chose Install in Sparkle's prompt; it downloads, installs, and relaunches.
        case installing(version: String)
        case failed(message: String)
    }
    public var phase: Phase
    public var lastChecked: Date?
    /// Sparkle's own setting: check hourly, then download and install in the background.
    public var checksAutomatically: Bool
    public init(phase: Phase = .idle, lastChecked: Date? = nil, checksAutomatically: Bool = true) {
        self.phase = phase; self.lastChecked = lastChecked; self.checksAutomatically = checksAutomatically
    }
}

/// Window chrome the AppKit shell drives and the pill view reads.
public enum ScreenEdge: String, Codable, Sendable { case top, bottom, left, right }

/// Single source of truth the views observe. NudgeCore's controller writes it; the shell writes the pill fields.
@MainActor @Observable
public final class NudgeState {
    public var rows: [PRRow] = []              // visible, sorted oldest-first
    public var snoozedRows: [PRRow] = []
    public var authoredRows: [AuthoredRow] = []
    public var authoredWrites: [String: AuthoredWriteAction] = [:]
    public var authoredIsComplete = true
    public internal(set) var authoredIsLoading = false
    public internal(set) var hasHiddenAuthoredRows = false
    // Successful capped pages can validate observed PRs, but say nothing about unobserved PRs.
    var authoredCappedIDs: Set<String>?
    var filteredAuthoredIDs: Set<String> = []
    public var newAuthoredIDs: Set<String> = []
    /// Incremented once per authored plan with a visual cue, even if the same PR changes twice.
    public var newAuthoredPulse = 0
    public var listFilter: ListFilterMode = .all
    public var status: SyncStatus = .starting
    public var isOffHours = false
    public var settings = NudgeSettings()
    public var knownOrgs: [OrgSummary] = []
    public var authoredOrgs: [OrgSummary] = []
    public var viewerLogin: String?
    /// Incremented once per new-request banner; views bounce on change.
    public var newRequestPulse = 0
    /// Requests bannered since the user last opened the pill or dropdown. The pill reads louder while one is showing.
    public var newRowIDs: Set<String> = []
    /// Incremented by the shell's reminder while new requests go unopened; the pill jiggles again on change.
    public var reminderPulse = 0
    public var resultsCapped = false           // "200+ results — some may be missing"
    /// Non-fatal sync notice shown in the footer while rows still display, e.g. SAML SSO gaps.
    public var notice: SyncProblem?
    /// nil when the updater is off: local builds have no Sparkle key.
    public var updates: UpdateStatus?

    // Pill chrome (written by the shell).
    public var pillExpanded = false
    public var pillEdge: ScreenEdge = .top
    public var pillDimmed = false

    public init() {}

    public var authoredNeedsYou: [AuthoredRow] { authoredRows.filter(\.needsYou) }
    public var authoredSnoozed: [AuthoredRow] { authoredRows.filter { $0.snoozedUntil != nil } }
    public var authoredWaiting: [AuthoredRow] { authoredRows.filter { !$0.needsYou && $0.snoozedUntil == nil } }
    public var oldest: PRRow? { rows.first }
    /// `rows` in the list's order, under Settings' Sort by and Group by.
    public var groups: [RowGroup] { RowArrangement.arrange(rows, sort: settings.sortBy, group: settings.groupBy) }
    public var orderedRows: [PRRow] { groups.flatMap(\.rows) }
    public var hasNewRows: Bool { !newRowIDs.isEmpty && rows.contains { newRowIDs.contains($0.id) } }

    public func acknowledgeNewRows() {
        if !newRowIDs.isEmpty { newRowIDs = [] }
    }

    public func acknowledgeNewAuthoredRows() {
        if !newAuthoredIDs.isEmpty { newAuthoredIDs = [] }
    }
}

/// What views can ask for. The shell assembles this from the controller plus AppKit-only behaviors.
public struct NudgeIntents {
    public var open: @MainActor (PRRow) -> Void
    /// nil runs every `runOnStart` action (or opens the PR when there are none).
    public var startReview: @MainActor (PRRow, ReviewAction.ID?) -> Void
    public var snooze: @MainActor (PRRow, SnoozeOption) -> Void
    public var unsnooze: @MainActor (PRRow) -> Void
    public var hide: @MainActor (PRRow) -> Void
    public var syncNow: @MainActor () -> Void
    public var updateSettings: @MainActor (_ change: (inout NudgeSettings) -> Void) -> Void
    public var openSettings: @MainActor () -> Void
    public var quit: @MainActor () -> Void
    /// Opens the menu bar dropdown (from the pill's context menu).
    public var openDropdown: @MainActor () -> Void = {}
    /// Hides the floating pill until the next new request (display mode is unchanged).
    public var dismissPill: @MainActor () -> Void = {}
    /// Checks the appcast quietly; the result lands in `NudgeState.updates`.
    public var checkForUpdates: @MainActor () -> Void = {}
    /// Opens the updater's own install prompt for the update `checkForUpdates` found.
    public var installUpdate: @MainActor () -> Void = {}
    /// Skips the available version, as Sparkle's own Skip This Version does.
    public var skipUpdate: @MainActor () -> Void = {}
    public var mute: @MainActor (AuthoredRow) -> Void = { _ in }
    public var snoozeAuthored: @MainActor (AuthoredRow, SnoozeOption) -> Void = { _, _ in }
    public var unsnoozeAuthored: @MainActor (AuthoredRow) -> Void = { _ in }
    public var runFix: @MainActor (AuthoredRow, ReviewAction.ID?) -> Void = { _, _ in }
    public var merge: @MainActor (AuthoredRow, String?) -> Void = { _, _ in }
    public var mergeFromBanner: @MainActor (AuthoredRow, AuthoredBanner.Merge) -> Void = { _, _ in }
    public var enableAutoMerge: @MainActor (AuthoredRow, MergeMethod?) -> Void = { _, _ in }
    public var requestReview: @MainActor (AuthoredRow) -> Void = { _ in }
    public var nudgeReviewers: @MainActor (AuthoredRow) -> Void = { _ in }
    public var setChecksForUpdatesAutomatically: @MainActor (Bool) -> Void = { _ in }

    public init(open: @escaping @MainActor (PRRow) -> Void = { _ in },
                startReview: @escaping @MainActor (PRRow, ReviewAction.ID?) -> Void = { _, _ in },
                snooze: @escaping @MainActor (PRRow, SnoozeOption) -> Void = { _, _ in },
                unsnooze: @escaping @MainActor (PRRow) -> Void = { _ in },
                hide: @escaping @MainActor (PRRow) -> Void = { _ in },
                syncNow: @escaping @MainActor () -> Void = {},
                updateSettings: @escaping @MainActor (_ change: (inout NudgeSettings) -> Void) -> Void = { _ in },
                openSettings: @escaping @MainActor () -> Void = {},
                quit: @escaping @MainActor () -> Void = {}) {
        self.open = open; self.startReview = startReview; self.snooze = snooze; self.unsnooze = unsnooze
        self.hide = hide; self.syncNow = syncNow; self.updateSettings = updateSettings
        self.openSettings = openSettings; self.quit = quit
    }
}

// MARK: - Notifications and actions (core plans, shell performs)

public struct PlannedNotification: Hashable, Sendable {
    public enum Kind: String, Sendable { case newRequest, redReminder, authProblem, actionFailed, authored }
    public let id: String           // notification identifier (requestKey for request kinds)
    public let kind: Kind
    public let title: String        // "alice requested your review"
    public let body: String         // "acme/api #4211 · Fix token refresh"
    public let rowID: String?
    public let url: URL?
    /// Each authored PR this banner describes, with the stage that made it relevant.
    public let authoredStages: [String: Stage]
    public let bannerMerge: AuthoredBanner.Merge?
    public init(id: String, kind: Kind, title: String, body: String, rowID: String?, url: URL?,
                authoredStages: [String: Stage] = [:], bannerMerge: AuthoredBanner.Merge? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.body = body; self.rowID = rowID; self.url = url
        self.authoredStages = authoredStages
        self.bannerMerge = bannerMerge
    }
}

public enum RenderedAction: Hashable, Sendable {
    /// Full zsh script text: `emulate -R zsh`, escaped exports, the user's template, self-delete trap.
    case shell(script: String)
    case url(URL)
}

// MARK: - Core APIs the UI and shell call. NudgeCore owns the implementations.

public enum WorkTime {
    /// Working seconds between two instants under `config`.
    public static func elapsed(from: Date, to: Date, config: WorkHoursConfig, calendar: Calendar = .current) -> TimeInterval {
        _workTimeElapsed(from, to, config, calendar)
    }
    /// Working intervals inside [from, to], for the breakdown timeline.
    public static func segments(from: Date, to: Date, config: WorkHoursConfig, calendar: Calendar = .current) -> [DateInterval] {
        _workTimeSegments(from, to, config, calendar)
    }
    public static func isWorking(at date: Date, config: WorkHoursConfig, calendar: Calendar = .current) -> Bool {
        _workTimeIsWorking(date, config, calendar)
    }
    /// Start of the next working window strictly after `date`; nil with zero working days.
    public static func nextStart(after date: Date, config: WorkHoursConfig, calendar: Calendar = .current) -> Date? {
        _workTimeNextStart(date, config, calendar)
    }
}

public enum SnoozeParser {
    /// Parses "45m", "2h", "1h30m", "4pm", "16:30", "tomorrow", "mon" into an end date after `now`.
    public static func parse(_ text: String, now: Date, config: WorkHoursConfig, calendar: Calendar = .current) -> Date? {
        _snoozeParse(text, now, config, calendar)
    }
    public static func resolve(_ option: SnoozeOption, now: Date, config: WorkHoursConfig, calendar: Calendar = .current) -> Date? {
        _snoozeResolve(option, now, config, calendar)
    }
}

public enum ActionRendering {
    /// Renders an action for one PR. Throws `ActionTemplateError` for invalid templates (token in single quotes,
    /// token in URL scheme/host, disallowed scheme, unparseable URL).
    public static func render(_ action: ReviewAction, pr: WaitingPR, allowedSchemes: [String]) throws -> RenderedAction {
        try _renderAction(action, pr, allowedSchemes)
    }
    /// Human-readable problems for the Settings editor; empty when valid.
    public static func problems(template: String, kind: ReviewAction.Kind, allowedSchemes: [String]) -> [String] {
        _actionProblems(template, kind, allowedSchemes)
    }
}

public struct ActionTemplateError: Error, Hashable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

// MARK: - Engine (NudgeCore implements; the shell drives it)

@MainActor
public protocol NudgeEngine: AnyObject {
    /// Called for every banner the planner decides to post.
    var onNotify: ((PlannedNotification) -> Void)? { get set }
    /// Called after every successful sync is applied, including incomplete snapshots.
    var onSnapshot: ((SyncSnapshot) -> Void)? { get set }
    func start()
    func stop()
    func syncNow()
    func handleWake()
    func snooze(_ row: PRRow, _ option: SnoozeOption)
    func unsnooze(_ row: PRRow)
    func mute(_ row: AuthoredRow)
    func snoozeAuthored(_ row: AuthoredRow, _ option: SnoozeOption)
    func unsnoozeAuthored(_ row: AuthoredRow)
    func writeAuthored(_ action: AuthoredWriteAction, row: AuthoredRow, method: MergeMethod?, banner: AuthoredBanner.Merge?,
                       confirm: (AuthoredWriteConfirmation) async -> [WriteReviewer]?) async -> SyncProblem?
    func hide(_ row: PRRow)
    func updateSettings(_ change: (inout NudgeSettings) -> Void)
    /// Records that the notification for `rowID` was acted on (e.g. snoozed from the banner).
    func row(withID rowID: String) -> PRRow?
}

public enum NudgeEngineFactory {
    /// `fixtureURL` (DEBUG `-NudgeFixture`) replaces GitHub with synthetic review requests and authored PRs.
    @MainActor public static func make(state: NudgeState, fixtureURL: URL? = nil) -> NudgeEngine {
        _makeEngine(state, fixtureURL)
    }
}
