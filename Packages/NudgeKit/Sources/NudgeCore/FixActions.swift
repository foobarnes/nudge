import Foundation

/// The actions and fallback destination for the violet button on an authored PR.
public enum FixActions {
    public enum Plan: Equatable, Sendable {
        case run([ReviewAction])
        case open(URL)
        case none
    }

    public static func matching(in actions: [ReviewAction], stage: Stage) -> [ReviewAction] {
        guard let fixStage = ReviewAction.FixStage(rawValue: stage.rawValue) else { return [] }
        return actions.filter { $0.runOn.contains(.fixMyPR) && $0.fixWhen.contains(fixStage) }
    }

    public static func plan(for pr: AuthoredPR, in actions: [ReviewAction], actionID: ReviewAction.ID? = nil) -> Plan {
        let matching = matching(in: actions, stage: pr.stage)
        if let actionID {
            return matching.first { $0.id == actionID }.map { .run([$0]) } ?? .none
        }
        let automatic = matching.filter(\.runsAutomatically)
        if !automatic.isEmpty { return .run(automatic) }
        let url = switch pr.stage {
        case .failing: pr.url.appendingPathComponent("checks")
        case .changes, .comments: pr.url.appendingPathComponent("files")
        case .conflict: pr.url.appendingPathComponent("conflicts")
        default: pr.url
        }
        return .open(url)
    }
}
