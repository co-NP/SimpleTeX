import SwiftUI

/// In-file find and replace bar shown above the editor (⌘F / ⌥⌘F).
struct FindBar: View {
    @Bindable var model: FindModel
    @FocusState private var focus: Field?

    private enum Field { case find, replace }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { model.showsReplace.toggle() } label: {
                    Image(systemName: model.showsReplace ? "chevron.down" : "chevron.right")
                        .frame(width: 12)
                }
                .buttonStyle(.borderless)
                .help("Show Replace")

                TextField("Find", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .find)
                    .onSubmit { model.next() }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        model.previous()
                        return .handled
                    }

                OptionToggle(label: ".*", help: "Regular expression", isOn: $model.isRegex)
                OptionToggle(label: "Aa", help: "Match case", isOn: $model.isCaseSensitive)
                OptionToggle(label: "W", help: "Whole word", isOn: $model.isWholeWord)

                Text(status)
                    .font(.ui(11).monospacedDigit())
                    .foregroundStyle(model.error == nil ? Color.secondary : Color.red)
                    .frame(minWidth: 70)

                Button { model.previous() } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless).help("Previous (⇧⌘G)")
                Button { model.next() } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.borderless).help("Next (⌘G)")
                Button("All") { model.selectAll() }
                    .controlSize(.small)
                    .help("Put a cursor on every match")
                    .disabled(model.matchCount == 0)
                Button("Done") { model.hide() }
                    .controlSize(.small)
            }
            if model.showsReplace {
                HStack(spacing: 6) {
                    Spacer().frame(width: 18)
                    TextField(model.isRegex ? "Replace ($1 for groups)" : "Replace", text: $model.replacement)
                        .textFieldStyle(.roundedBorder)
                        .focused($focus, equals: .replace)
                        .onSubmit { model.replaceCurrent() }
                    Button("Replace") { model.replaceCurrent() }
                        .controlSize(.small)
                        .disabled(model.matchCount == 0)
                    Button("Replace All") { model.replaceAll() }
                        .controlSize(.small)
                        .disabled(model.matchCount == 0)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .interfaceFont()
        .onExitCommand { model.hide() }
        .onAppear { focus = .find }
        .onChange(of: model.focusRequest) { focus = .find }
        .onChange(of: model.query) { model.refresh(selectNearest: true) }
        .onChange(of: model.isRegex) { model.refresh(selectNearest: true) }
        .onChange(of: model.isCaseSensitive) { model.refresh(selectNearest: true) }
        .onChange(of: model.isWholeWord) { model.refresh(selectNearest: true) }
    }

    private var status: String {
        if let error = model.error { return error }
        guard !model.query.isEmpty else { return "" }
        if model.matchCount == 0 { return "No matches" }
        let more = model.matchCount >= FindModel.maximumMatches ? "+" : ""
        if let current = model.currentIndex { return "\(current + 1) of \(model.matchCount)\(more)" }
        return "\(model.matchCount)\(more) matches"
    }
}
