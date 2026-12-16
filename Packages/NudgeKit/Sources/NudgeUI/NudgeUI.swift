import NudgeCore
import SwiftUI

// NudgeUI: design tokens and SwiftUI views. Views read `NudgeState` and call `NudgeIntents`; no AppKit windows here.
public enum NudgeUI {}

extension NudgeIntents {
    /// A binding that writes through `updateSettings`.
    @MainActor
    func setting<Value>(_ keyPath: WritableKeyPath<NudgeSettings, Value>, from state: NudgeState) -> Binding<Value> {
        Binding(get: { state.settings[keyPath: keyPath] },
                set: { value in updateSettings { $0[keyPath: keyPath] = value } })
    }
}
