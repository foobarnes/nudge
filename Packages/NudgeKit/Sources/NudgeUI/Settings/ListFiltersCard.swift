import NudgeCore
import SwiftUI

struct ListFiltersCard: View {
    @Binding var filters: [ListFilter]
    @FocusState private var editingValue: UUID?

    var body: some View {
        SettingsCard {
            SettingsLabel("Filters")
            Text("Matching PRs stay out of the list, the counts and notifications.")
                .font(Tokens.Typo.rowSubtitle)
                .foregroundStyle(Tokens.Palette.settingsSecondary)
            ForEach(filters) { rule in
                ruleRow(rule)
            }
            HStack {
                Button {
                    let rule = ListFilter(lane: .review, field: .author, value: "")
                    filters.append(rule)
                    editingValue = rule.id
                } label: {
                    Label("Add filter", systemImage: "plus")
                }
                Text("Author, label, repo, base branch, size or title")
                    .font(Tokens.Typo.rowSubtitle)
                    .foregroundStyle(Tokens.Palette.settingsSecondary)
            }
        }
    }

    private func ruleRow(_ rule: ListFilter) -> some View {
        let lane = SelectionPicker(title: "Pull requests to hide", selection: binding(\.lane, for: rule), options: [
            (.review, "review requests"), (.authored, "your PRs"), (.both, "both"),
        ])
        let field = SelectionPicker(title: "Match by", selection: binding(\.field, for: rule),
                                    options: ListFilter.Field.allCases.map { ($0, $0.phrase) })
        let remove = Button {
            filters.removeAll { $0.id == rule.id }
        } label: {
            Image(systemName: "xmark")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Remove filter")

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Hide").fixedSize()
                lane
                field
                Spacer(minLength: 0)
                remove
            }
            valueEditor(rule)
        }
        .controlSize(.small)
        .padding(8)
        .background(Tokens.Palette.settingsField, in: .rect(cornerRadius: Tokens.Radius.settingsField))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func valueEditor(_ rule: ListFilter) -> some View {
        if rule.field == .size {
            let options = DiffSize.allCases.map { (String(describing: $0), $0.title) }
            let value = binding(\.value, for: rule)
            SelectionPicker(title: "Diff size", selection: Binding(
                get: {
                    let key = value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return options.contains { $0.0 == key } ? key : ""
                }, set: { value.wrappedValue = $0 }), options: [("", "Choose size")] + options)
        } else {
            TextField(rule.field.placeholder, text: binding(\.value, for: rule))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(rule.field.valueLabel)
                .focused($editingValue, equals: rule.id)
        }
    }

    private func binding<Value>(_ key: WritableKeyPath<ListFilter, Value>, for rule: ListFilter) -> Binding<Value> {
        Binding {
            (filters.first { $0.id == rule.id } ?? rule)[keyPath: key]
        } set: { value in
            guard let index = filters.firstIndex(where: { $0.id == rule.id }) else { return }
            var updated = filters[index]
            updated[keyPath: key] = value
            if updated.field != filters[index].field { updated.value = "" }
            filters[index] = updated
        }
    }
}

private extension ListFilter.Field {
    var phrase: String {
        switch self {
        case .author: "by"
        case .label: "labeled"
        case .repo: "in repos like"
        case .baseBranch: "targeting"
        case .size: "sized"
        case .title: "titled like"
        }
    }

    var valueLabel: String {
        switch self {
        case .author: "Author login"
        case .label: "Label name"
        case .repo: "Repository pattern"
        case .baseBranch: "Base branch"
        case .size: "Diff size"
        case .title: "Text in title"
        }
    }

    var placeholder: String {
        switch self {
        case .repo: "owner/repo-*"
        default: valueLabel
        }
    }
}
