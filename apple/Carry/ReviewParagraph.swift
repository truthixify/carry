import SwiftUI

struct ReviewParagraph:View {
    let desk:Desk
    @State private var change:ParagraphChange
    @State private var wording:String
    @State private var failed=false
    @State private var expired=false
    @FocusState private var editing:Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    init(desk:Desk,change:ParagraphChange) {
        self.desk=desk
        _change=State(initialValue:change)
        _wording=State(initialValue:change.working.bodyText)
    }

    private var deadline:Int64? {
        [desk.session?.expiresAt,desk.account?.offlineUntil].compactMap{$0}.min()
    }
    private var available:Bool {
        !expired && desk.revisionForParagraph(change) != nil
    }
    private var canApply:Bool {
        phase == .active && available && desk.stored && !desk.busy &&
            wording != change.working.bodyText && wording.utf16.count<=100_000
    }

    var body:some View {
        Form {
            if available {
                Section("Revision \(change.previousRevision)") {
                    passage(change.earlier.bodyText)
                    Button("Use earlier text") {choose(change.earlier.bodyText)}
                        .disabled(wording==change.earlier.bodyText)
                }
                Section("Saved revision \(change.savedRevision)") {
                    passage(change.saved.bodyText)
                    Button("Use saved text") {choose(change.saved.bodyText)}
                        .disabled(wording==change.saved.bodyText)
                }
                if change.working.bodyText != change.saved.bodyText {
                    Section("On this device") {
                        passage(change.working.bodyText)
                        Button("Use draft text") {choose(change.working.bodyText)}
                            .disabled(wording==change.working.bodyText)
                    }
                }
                Section {
                    TextField("Draft wording",text:$wording,axis:.vertical)
                        .lineLimit(3...12).focused($editing)
                        .accessibilityIdentifier("history.wording")
                    if wording.utf16.count>100_000 {Text("This paragraph is too long to save.")}
                    if failed {Text("Couldn’t update this draft. Check storage and reopen the comparison.")}
                } header: {
                    Text("Text to keep")
                } footer: {
                    Text("Edit or combine the wording here. Only this paragraph changes in your local draft. Formatting and comments on replaced words may need review. Save the note to sync.")
                }
            } else {
                Text("This comparison is out of date. Reopen History to check the current note.")
            }
        }
        .navigationTitle("Section \(change.number)").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge:.bottom) {
            Button {
                guard canApply else {return}
                editing=false
                failed = !desk.applyParagraph(change,text:wording)
            } label:{
                Text("Apply to draft").frame(maxWidth:.infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(!canApply).padding(.horizontal).padding(.vertical,8).background(.bar)
        }
        .toolbar {
            ToolbarItem(placement:.cancellationAction) {
                Button("Cancel"){dismiss()}.accessibilityLabel("Cancel")
            }
            ToolbarItemGroup(placement:.keyboard) {
                Spacer()
                Button("Done"){editing=false}
            }
        }
        .task(id:deadline) {
            expired=false
            guard let deadline else {return}
            let delay=deadline.asDate.timeIntervalSinceNow
            if delay>0 {do {try await Task.sleep(for:.seconds(delay))}catch{return}}
            guard !Task.isCancelled else {return}
            expired=true
        }
        .accessibilityHidden(phase != .active || desk.locked)
        .overlay {if phase != .active || desk.locked {PrivacyCover()}}
    }
    private func choose(_ text:String) {
        editing=false
        failed=false
        wording=text
    }
    @ViewBuilder private func passage(_ text:String)->some View {
        if text.isEmpty {Text("Empty paragraph").foregroundStyle(.secondary).italic()}
        else {Text(verbatim:text).textSelection(.enabled)}
    }
}
