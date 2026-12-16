import NudgeCore
import SwiftUI

/// A single choice shown as a native macOS pop-up. The visible caption lives in the surrounding row.
struct SelectionPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.value) { option in
                Text(option.title).tag(option.value)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}

struct DisplayModePicker: View {
    let state: NudgeState
    let intents: NudgeIntents

    var body: some View {
        SelectionPicker(title: "Show timers", selection: intents.setting(\.displayMode, from: state),
                        options: DisplayMode.allCases.map { ($0, $0.title) })
            .accessibilityHint(state.settings.displayMode.hint)
    }
}

extension DisplayMode {
    public var title: String {
        switch self {
        case .menuBarOnly: "Menu bar only"
        case .widgetAlways: "Always show widget"
        case .auto: "Automatic"
        }
    }

    var hint: String {
        switch self {
        case .menuBarOnly: "Timers live in the menu bar only."
        case .widgetAlways: "The floating pill stays on screen, even when nothing is waiting."
        case .auto: "The floating pill appears only while a review is waiting."
        }
    }
}
